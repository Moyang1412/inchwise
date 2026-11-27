use crate::ai::DeepSeekClient;
use crate::credentials::{
    CredentialProvider, CredentialStatusSnapshot, CredentialStore, SaveCredentialsInput,
    SecretString, DEFAULT_AI_BASE_URL, DEFAULT_AI_MODEL,
};
use crate::ManagedCredentialStore;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MigrateKeychainResult {
    pub migrated_providers: Vec<CredentialProvider>,
    pub status: CredentialStatusSnapshot,
}

#[derive(Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TestAiConnectionInput {
    pub base_url: Option<String>,
    pub model: Option<String>,
    pub api_key: Option<String>,
}

impl std::fmt::Debug for TestAiConnectionInput {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("TestAiConnectionInput")
            .field("base_url", &self.base_url)
            .field("model", &self.model)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TestAiConnectionResult {
    pub ok: bool,
    pub message: String,
}

pub fn get_credential_status_inner(store: &CredentialStore) -> CredentialStatusSnapshot {
    store.masked_status()
}

pub fn save_credentials_inner(
    store: &CredentialStore,
    input: SaveCredentialsInput,
) -> Result<CredentialStatusSnapshot, String> {
    store
        .save_integration_credentials(input)
        .map_err(|e| e.to_string())?;
    Ok(store.masked_status())
}

pub fn migrate_keychain_credentials_inner(
    store: &CredentialStore,
) -> Result<MigrateKeychainResult, String> {
    let migrated = store
        .migrate_keychain_to_local_file()
        .map_err(|e| e.to_string())?;
    let status = store.masked_status();
    Ok(MigrateKeychainResult {
        migrated_providers: migrated,
        status,
    })
}

pub async fn test_ai_connection_inner(
    store: &CredentialStore,
    input: TestAiConnectionInput,
) -> Result<TestAiConnectionResult, String> {
    let client = if let Some(raw_key) = input
        .api_key
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let status = store.masked_status();
        let base_url = input
            .base_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(if status.ai.base_url.is_empty() {
                DEFAULT_AI_BASE_URL
            } else {
                &status.ai.base_url
            });
        let model = input
            .model
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(if status.ai.model.is_empty() {
                DEFAULT_AI_MODEL
            } else {
                &status.ai.model
            });
        DeepSeekClient::new(base_url, model, SecretString::new(raw_key.to_string()))
            .map_err(|e| e.to_string())?
    } else {
        let mut cfg = store.resolve_ai_config().map_err(|e| e.to_string())?;
        if let Some(base) = input
            .base_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            cfg.base_url = base.to_string();
        }
        if let Some(model) = input
            .model
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            cfg.model = model.to_string();
        }
        DeepSeekClient::from_ai_config(cfg).map_err(|e| e.to_string())?
    };

    match client.test_connection().await {
        Ok(message) => Ok(TestAiConnectionResult { ok: true, message }),
        Err(err) => Err(err.to_string()),
    }
}

#[tauri::command]
pub fn get_credential_status(
    cred_store: tauri::State<'_, ManagedCredentialStore>,
) -> CredentialStatusSnapshot {
    get_credential_status_inner(cred_store.inner().inner())
}

#[tauri::command]
pub fn save_credentials(
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    input: SaveCredentialsInput,
) -> Result<CredentialStatusSnapshot, String> {
    save_credentials_inner(cred_store.inner().inner(), input)
}

#[tauri::command]
pub fn migrate_keychain_credentials(
    cred_store: tauri::State<'_, ManagedCredentialStore>,
) -> Result<MigrateKeychainResult, String> {
    migrate_keychain_credentials_inner(cred_store.inner().inner())
}

#[tauri::command]
pub async fn test_ai_connection(
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    input: Option<TestAiConnectionInput>,
) -> Result<TestAiConnectionResult, String> {
    let store = cred_store.arc();
    test_ai_connection_inner(&store, input.unwrap_or_default()).await
}
