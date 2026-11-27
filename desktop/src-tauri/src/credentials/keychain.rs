use super::{CredentialError, CredentialProvider, SecretString};
#[cfg(target_os = "macos")]
use super::normalize_key;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum KeychainLookupStatus {
    Present,
    NotFound,
    #[cfg_attr(not(target_os = "macos"), allow(dead_code))]
    Unreadable,
}

pub(crate) trait KeychainBackend: Send + Sync {
    fn exists(&self, provider: CredentialProvider) -> KeychainLookupStatus;
    fn read(&self, provider: CredentialProvider) -> Result<Option<SecretString>, CredentialError>;
    fn save(&self, provider: CredentialProvider, secret: &SecretString)
        -> Result<(), CredentialError>;
    fn delete(&self, provider: CredentialProvider) -> Result<(), CredentialError>;
}

pub(crate) struct SystemKeychainBackend;

#[cfg(target_os = "macos")]
mod macos_ffi {
    use super::*;
    use core_foundation_sys::base::{kCFAllocatorDefault, CFRelease, CFTypeRef, OSStatus};
    use core_foundation_sys::data::{CFDataCreate, CFDataGetBytePtr, CFDataGetLength, CFDataRef};
    use core_foundation_sys::dictionary::{
        kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks, CFDictionaryCreateMutable,
        CFDictionaryRef, CFDictionarySetValue, CFMutableDictionaryRef,
    };
    use core_foundation_sys::number::kCFBooleanTrue;
    use core_foundation_sys::string::{kCFStringEncodingUTF8, CFStringCreateWithBytes, CFStringRef};
    use std::ffi::c_void;

    const SERVICE_NAME: &str = "local.cutloom.native.integrations";
    const ERR_SEC_SUCCESS: OSStatus = 0;
    const ERR_SEC_ITEM_NOT_FOUND: OSStatus = -25300;

    #[link(name = "Security", kind = "framework")]
    extern "C" {
        static kSecClass: CFStringRef;
        static kSecClassGenericPassword: CFTypeRef;
        static kSecAttrService: CFStringRef;
        static kSecAttrAccount: CFStringRef;
        static kSecAttrLabel: CFStringRef;
        static kSecValueData: CFStringRef;
        static kSecReturnData: CFStringRef;

        fn SecItemCopyMatching(query: CFDictionaryRef, result: *mut CFTypeRef) -> OSStatus;
        fn SecItemAdd(attributes: CFDictionaryRef, result: *mut CFTypeRef) -> OSStatus;
        fn SecItemDelete(query: CFDictionaryRef) -> OSStatus;
    }

    struct CfOwned(CFTypeRef);

    impl Drop for CfOwned {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe {
                    CFRelease(self.0);
                }
                self.0 = std::ptr::null();
            }
        }
    }

    fn cf_string(text: &str) -> Result<CfOwned, CredentialError> {
        let ptr = unsafe {
            CFStringCreateWithBytes(
                kCFAllocatorDefault,
                text.as_ptr(),
                text.len() as isize,
                kCFStringEncodingUTF8,
                0,
            )
        };
        if ptr.is_null() {
            return Err(CredentialError::Keychain(
                "unable to allocate CFString for keychain query".into(),
            ));
        }
        Ok(CfOwned(ptr.cast()))
    }

    fn base_query(
        provider: CredentialProvider,
    ) -> Result<(CfOwned, CfOwned, CfOwned), CredentialError> {
        let dict = unsafe {
            CFDictionaryCreateMutable(
                kCFAllocatorDefault,
                0,
                &kCFTypeDictionaryKeyCallBacks,
                &kCFTypeDictionaryValueCallBacks,
            )
        };
        if dict.is_null() {
            return Err(CredentialError::Keychain(
                "unable to allocate CFDictionary for keychain query".into(),
            ));
        }
        let dict_guard = CfOwned(dict.cast());
        let service = cf_string(SERVICE_NAME)?;
        let account = cf_string(provider.keychain_account())?;
        unsafe {
            CFDictionarySetValue(
                dict as CFMutableDictionaryRef,
                kSecClass.cast::<c_void>(),
                kSecClassGenericPassword,
            );
            CFDictionarySetValue(
                dict as CFMutableDictionaryRef,
                kSecAttrService.cast::<c_void>(),
                service.0,
            );
            CFDictionarySetValue(
                dict as CFMutableDictionaryRef,
                kSecAttrAccount.cast::<c_void>(),
                account.0,
            );
        }
        Ok((dict_guard, service, account))
    }

    pub(super) fn exists(provider: CredentialProvider) -> KeychainLookupStatus {
        let Ok((dict, _svc, _acc)) = base_query(provider) else {
            return KeychainLookupStatus::Unreadable;
        };
        // CRITICAL: Never set kSecReturnData here so macOS does not prompt on status checks.
        let status = unsafe {
            SecItemCopyMatching(dict.0.cast::<_>(), std::ptr::null_mut())
        };
        match status {
            ERR_SEC_SUCCESS => KeychainLookupStatus::Present,
            ERR_SEC_ITEM_NOT_FOUND => KeychainLookupStatus::NotFound,
            _ => KeychainLookupStatus::Unreadable,
        }
    }

    pub(super) fn read(
        provider: CredentialProvider,
    ) -> Result<Option<SecretString>, CredentialError> {
        let (dict, _svc, _acc) = base_query(provider)?;
        unsafe {
            CFDictionarySetValue(
                dict.0 as CFMutableDictionaryRef,
                kSecReturnData.cast::<c_void>(),
                kCFBooleanTrue.cast::<c_void>(),
            );
        }
        let mut result: CFTypeRef = std::ptr::null();
        let status = unsafe { SecItemCopyMatching(dict.0.cast::<_>(), &mut result) };
        if status == ERR_SEC_ITEM_NOT_FOUND {
            return Ok(None);
        }
        if status != ERR_SEC_SUCCESS {
            return Err(CredentialError::Keychain(format!(
                "SecItemCopyMatching failed with OSStatus {status}"
            )));
        }
        let _res_guard = CfOwned(result);
        if result.is_null() {
            return Ok(None);
        }
        let data_ref: CFDataRef = result.cast();
        let len = unsafe { CFDataGetLength(data_ref) };
        if len <= 0 {
            return Ok(None);
        }
        let ptr = unsafe { CFDataGetBytePtr(data_ref) };
        if ptr.is_null() {
            return Ok(None);
        }
        let bytes = unsafe { std::slice::from_raw_parts(ptr, len as usize) };
        let Ok(raw) = std::str::from_utf8(bytes) else {
            return Err(CredentialError::InvalidKeyFormat(provider));
        };
        normalize_key(raw)
            .ok_or(CredentialError::InvalidKeyFormat(provider))
            .map(Some)
    }

    pub(super) fn save(
        provider: CredentialProvider,
        secret: &SecretString,
    ) -> Result<(), CredentialError> {
        delete(provider)?;
        let (dict, _svc, _acc) = base_query(provider)?;
        let label = cf_string(&format!("Inchwise — {}", provider.keychain_account()))?;
        let raw_bytes = secret.expose_secret().as_bytes();
        let data_ptr = unsafe {
            CFDataCreate(kCFAllocatorDefault, raw_bytes.as_ptr(), raw_bytes.len() as isize)
        };
        if data_ptr.is_null() {
            return Err(CredentialError::Keychain(
                "unable to allocate CFData for keychain item".into(),
            ));
        }
        let _data_guard = CfOwned(data_ptr.cast());
        unsafe {
            CFDictionarySetValue(
                dict.0 as CFMutableDictionaryRef,
                kSecValueData.cast::<c_void>(),
                data_ptr.cast::<c_void>(),
            );
            CFDictionarySetValue(
                dict.0 as CFMutableDictionaryRef,
                kSecAttrLabel.cast::<c_void>(),
                label.0,
            );
        }
        let status = unsafe { SecItemAdd(dict.0.cast::<_>(), std::ptr::null_mut()) };
        if status != ERR_SEC_SUCCESS {
            return Err(CredentialError::Keychain(format!(
                "SecItemAdd failed with OSStatus {status}"
            )));
        }
        Ok(())
    }

    pub(super) fn delete(provider: CredentialProvider) -> Result<(), CredentialError> {
        let (dict, _svc, _acc) = base_query(provider)?;
        let status = unsafe { SecItemDelete(dict.0.cast::<_>()) };
        if status != ERR_SEC_SUCCESS && status != ERR_SEC_ITEM_NOT_FOUND {
            return Err(CredentialError::Keychain(format!(
                "SecItemDelete failed with OSStatus {status}"
            )));
        }
        Ok(())
    }
}

impl KeychainBackend for SystemKeychainBackend {
    fn exists(&self, provider: CredentialProvider) -> KeychainLookupStatus {
        #[cfg(target_os = "macos")]
        {
            macos_ffi::exists(provider)
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = provider;
            KeychainLookupStatus::NotFound
        }
    }

    fn read(&self, provider: CredentialProvider) -> Result<Option<SecretString>, CredentialError> {
        #[cfg(target_os = "macos")]
        {
            macos_ffi::read(provider)
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = provider;
            Ok(None)
        }
    }

    fn save(
        &self,
        provider: CredentialProvider,
        secret: &SecretString,
    ) -> Result<(), CredentialError> {
        #[cfg(target_os = "macos")]
        {
            macos_ffi::save(provider, secret)
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = (provider, secret);
            Err(CredentialError::Keychain(
                "OS keychain is only supported on macOS".into(),
            ))
        }
    }

    fn delete(&self, provider: CredentialProvider) -> Result<(), CredentialError> {
        #[cfg(target_os = "macos")]
        {
            macos_ffi::delete(provider)
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = provider;
            Ok(())
        }
    }
}
