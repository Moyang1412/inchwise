use serde::Serialize;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, Runtime, Window, WindowEvent};
use tauri_plugin_positioner::{Position, WindowExt};

pub mod win_theme;

pub use crate::commands::{EVENT_SYSTEM_THEME_CHANGED, EVENT_TRAY_NAVIGATE_ACCOUNT};
pub use win_theme::{tray_icon_for_theme, SystemThemeChangedEvent, WindowsTrayTheme};
pub const TRAY_ID: &str = "main-tray";
pub const TRAY_WINDOW_LABEL: &str = "tray-card";
pub const MAIN_WINDOW_LABEL: &str = "main";
pub const TRAY_DEBOUNCE_WINDOW: Duration = Duration::from_millis(250);

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TrayNavigateAccountPayload {
    pub brand: Option<String>,
    pub platform: Option<String>,
    pub account_id: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayClickAction {
    Show,
    Hide,
    IgnoreDebounced,
    Noop,
}

#[derive(Debug, Default)]
pub struct TrayDebounceGuard {
    last_focus_lost_at: Option<Instant>,
    debounce_window: Duration,
}

impl TrayDebounceGuard {
    pub fn new(debounce_window: Duration) -> Self {
        Self {
            last_focus_lost_at: None,
            debounce_window,
        }
    }

    pub fn on_focus_lost(&mut self, now: Instant) {
        self.last_focus_lost_at = Some(now);
    }

    pub fn on_tray_event(
        &mut self,
        is_left_click_up: bool,
        is_visible: bool,
        now: Instant,
    ) -> TrayClickAction {
        if !is_left_click_up {
            return TrayClickAction::Noop;
        }
        self.on_left_click_up(is_visible, now)
    }

    pub fn on_left_click_up(&mut self, is_visible: bool, now: Instant) -> TrayClickAction {
        if is_visible {
            self.last_focus_lost_at = None;
            return TrayClickAction::Hide;
        }
        if let Some(prev) = self.last_focus_lost_at {
            if now.saturating_duration_since(prev) < self.debounce_window {
                self.last_focus_lost_at = None;
                return TrayClickAction::IgnoreDebounced;
            }
        }
        self.last_focus_lost_at = None;
        TrayClickAction::Show
    }
}

pub struct ManagedTrayState {
    pub debounce: Mutex<TrayDebounceGuard>,
    pub visible: AtomicBool,
}

impl Default for ManagedTrayState {
    fn default() -> Self {
        Self::new()
    }
}

impl ManagedTrayState {
    pub fn new() -> Self {
        Self {
            debounce: Mutex::new(TrayDebounceGuard::new(TRAY_DEBOUNCE_WINDOW)),
            visible: AtomicBool::new(true),
        }
    }
}

fn wake_and_focus_main_window<R: Runtime>(app: &AppHandle<R>) -> Result<(), String> {
    if let Some(tray_win) = app.get_webview_window(TRAY_WINDOW_LABEL) {
        let _ = tray_win.hide();
    }
    let main_win = app
        .get_webview_window(MAIN_WINDOW_LABEL)
        .ok_or_else(|| "main window is not available".to_string())?;
    if main_win.is_minimized().unwrap_or(false) {
        main_win.unminimize().map_err(|e| e.to_string())?;
    }
    main_win.show().map_err(|e| e.to_string())?;
    main_win.set_focus().map_err(|e| e.to_string())?;
    Ok(())
}

pub fn setup_tray<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<()> {
    #[cfg(target_os = "macos")]
    let icon = tauri::include_image!("icons/tray-template.png");
    #[cfg(target_os = "windows")]
    let initial_win_theme = win_theme::read_apps_use_light_theme();
    #[cfg(target_os = "windows")]
    let icon = win_theme::tray_icon_for_theme(initial_win_theme);
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    let icon = tauri::include_image!("icons/tray-win.png");

    let builder = TrayIconBuilder::with_id(TRAY_ID)
        .icon(icon)
        .tooltip("积微 Inchwise")
        .show_menu_on_left_click(false);

    #[cfg(target_os = "macos")]
    let builder = builder.icon_as_template(true);

    builder
        .on_tray_icon_event(|tray, event| {
            let app = tray.app_handle();
            tauri_plugin_positioner::on_tray_event(app, &event);

            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                let Some(tray_win) = app.get_webview_window(TRAY_WINDOW_LABEL) else {
                    return;
                };
                let is_visible = tray_win.is_visible().unwrap_or(false);
                let action = if let Some(state) = app.try_state::<ManagedTrayState>() {
                    if let Ok(mut guard) = state.debounce.lock() {
                        guard.on_left_click_up(is_visible, Instant::now())
                    } else if is_visible {
                        TrayClickAction::Hide
                    } else {
                        TrayClickAction::Show
                    }
                } else if is_visible {
                    TrayClickAction::Hide
                } else {
                    TrayClickAction::Show
                };

                match action {
                    TrayClickAction::Hide => {
                        let _ = tray_win.hide();
                    }
                    TrayClickAction::Show => {
                        let _ = tray_win
                            .move_window_constrained(Position::TrayCenter)
                            .or_else(|_| tray_win.move_window(Position::TrayCenter));
                        let _ = tray_win.show();
                        let _ = tray_win.set_focus();
                    }
                    TrayClickAction::IgnoreDebounced | TrayClickAction::Noop => {}
                }
            }
        })
        .build(app)?;

    #[cfg(target_os = "windows")]
    win_theme::spawn_windows_theme_watcher(app.clone(), initial_win_theme);

    Ok(())
}

pub fn handle_tray_window_event<R: Runtime>(window: &Window<R>, event: &WindowEvent) {
    if window.label() != TRAY_WINDOW_LABEL {
        return;
    }
    if let WindowEvent::Focused(false) = event {
        if window.is_visible().unwrap_or(false) {
            if let Some(state) = window.app_handle().try_state::<ManagedTrayState>() {
                if let Ok(mut guard) = state.debounce.lock() {
                    guard.on_focus_lost(Instant::now());
                }
            }
            let _ = window.hide();
        }
    }
}

#[tauri::command]
pub fn set_tray_visible<R: Runtime>(
    app: AppHandle<R>,
    state: tauri::State<'_, ManagedTrayState>,
    visible: bool,
) -> Result<bool, String> {
    state.visible.store(visible, Ordering::SeqCst);
    if let Some(tray) = app.tray_by_id(TRAY_ID) {
        tray.set_visible(visible).map_err(|e| e.to_string())?;
    }
    if !visible {
        if let Some(tray_win) = app.get_webview_window(TRAY_WINDOW_LABEL) {
            let _ = tray_win.hide();
        }
    }
    Ok(visible)
}

#[tauri::command]
pub fn show_main_window<R: Runtime>(app: AppHandle<R>) -> Result<(), String> {
    wake_and_focus_main_window(&app)
}

#[tauri::command]
pub fn open_account_from_tray<R: Runtime>(
    app: AppHandle<R>,
    brand: Option<String>,
    platform: Option<String>,
    account_id: Option<String>,
) -> Result<(), String> {
    wake_and_focus_main_window(&app)?;
    app.emit_to(
        MAIN_WINDOW_LABEL,
        EVENT_TRAY_NAVIGATE_ACCOUNT,
        TrayNavigateAccountPayload {
            brand,
            platform,
            account_id,
        },
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

#[tauri::command]
pub fn hide_tray_card<R: Runtime>(app: AppHandle<R>) -> Result<(), String> {
    if let Some(tray_win) = app.get_webview_window(TRAY_WINDOW_LABEL) {
        tray_win.hide().map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    const PNG_MAGIC: &[u8; 8] = b"\x89PNG\r\n\x1a\n";
    const TRAY_TEMPLATE_PNG: &[u8] = include_bytes!("../../icons/tray-template.png");
    const TRAY_WIN_PNG: &[u8] = include_bytes!("../../icons/tray-win.png");
    const TAURI_CONF_JSON: &str = include_str!("../../tauri.conf.json");
    const DEFAULT_CAPABILITY_JSON: &str = include_str!("../../capabilities/default.json");
    const TRAY_CAPABILITY_JSON: &str = include_str!("../../capabilities/tray-card.json");

    fn read_png_ihdr_dimensions(bytes: &[u8]) -> (u32, u32) {
        assert!(bytes.len() >= 24, "PNG too short");
        assert_eq!(&bytes[..8], PNG_MAGIC, "invalid PNG signature");
        assert_eq!(&bytes[12..16], b"IHDR", "missing IHDR chunk");
        let width = u32::from_be_bytes(bytes[16..20].try_into().unwrap());
        let height = u32::from_be_bytes(bytes[20..24].try_into().unwrap());
        (width, height)
    }

    #[test]
    fn tray_debounce_guard_state_machine() {
        let mut guard = TrayDebounceGuard::new(Duration::from_millis(250));
        let t0 = Instant::now();

        // Non-left-up events are ignored
        assert_eq!(guard.on_tray_event(false, false, t0), TrayClickAction::Noop);
        assert_eq!(guard.on_tray_event(false, true, t0), TrayClickAction::Noop);

        // First click when hidden -> Show
        assert_eq!(
            guard.on_left_click_up(false, t0),
            TrayClickAction::Show
        );

        // Click when visible -> Hide
        assert_eq!(
            guard.on_left_click_up(true, t0 + Duration::from_millis(50)),
            TrayClickAction::Hide
        );

        // Focus lost just before click up within 250ms -> IgnoreDebounced
        let t1 = t0 + Duration::from_millis(500);
        guard.on_focus_lost(t1);
        assert_eq!(
            guard.on_left_click_up(false, t1 + Duration::from_millis(120)),
            TrayClickAction::IgnoreDebounced
        );

        // Next click outside debounce window -> Show
        let t2 = t1 + Duration::from_millis(600);
        guard.on_focus_lost(t2);
        assert_eq!(
            guard.on_left_click_up(false, t2 + Duration::from_millis(250)),
            TrayClickAction::Show
        );
    }

    #[test]
    fn tray_navigate_payload_serializes_camel_case() {
        let payload = TrayNavigateAccountPayload {
            brand: Some("示例品牌".to_string()),
            platform: Some("B站".to_string()),
            account_id: Some("acc-123".to_string()),
        };
        let json = serde_json::to_value(&payload).unwrap();
        assert_eq!(json["brand"], "示例品牌");
        assert_eq!(json["platform"], "B站");
        assert_eq!(json["accountId"], "acc-123");
        assert!(json.get("account_id").is_none());
    }

    #[test]
    fn embedded_tray_icons_are_valid_pngs() {
        let (tw, th) = read_png_ihdr_dimensions(TRAY_TEMPLATE_PNG);
        assert_eq!((tw, th), (44, 44));
        let (ww, wh) = read_png_ihdr_dimensions(TRAY_WIN_PNG);
        assert_eq!((ww, wh), (32, 32));
    }

    #[test]
    fn tauri_conf_and_capabilities_isolation_contract() {
        let conf: Value = serde_json::from_str(TAURI_CONF_JSON).unwrap();
        let windows = conf["app"]["windows"].as_array().unwrap();
        let tray_win = windows
            .iter()
            .find(|w| w["label"] == "tray-card")
            .expect("tray-card window missing from tauri.conf.json");

        assert_eq!(tray_win["url"], "tray.html");
        assert_eq!(tray_win["width"], 344);
        assert_eq!(tray_win["height"], 460);
        assert_eq!(tray_win["visible"], false);
        assert_eq!(tray_win["decorations"], false);
        assert_eq!(tray_win["skipTaskbar"], true);
        assert_eq!(tray_win["alwaysOnTop"], true);
        assert_eq!(tray_win["resizable"], false);
        assert_eq!(tray_win["focus"], false);
        assert_eq!(tray_win["transparent"], true);
        assert_eq!(tray_win["noRedirectionBitmap"], true);
        assert_eq!(tray_win["shadow"], true);

        let csp = conf["app"]["security"]["csp"]
            .as_str()
            .expect("CSP must be configured");
        assert!(csp.contains("inchwise-media:"));
        assert!(csp.contains("http://inchwise-media.localhost"));
        assert!(csp.contains("https://inchwise-media.localhost"));
        assert!(csp.contains("ipc:"));
        assert!(csp.contains("http://ipc.localhost"));
        assert!(csp.contains("https://ipc.localhost"));

        let default_cap: Value = serde_json::from_str(DEFAULT_CAPABILITY_JSON).unwrap();
        assert_eq!(
            default_cap["windows"].as_array().unwrap(),
            &[Value::String("main".to_string())]
        );

        let tray_cap: Value = serde_json::from_str(TRAY_CAPABILITY_JSON).unwrap();
        assert_eq!(
            tray_cap["windows"].as_array().unwrap(),
            &[Value::String("tray-card".to_string())]
        );
        let perms: Vec<&str> = tray_cap["permissions"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap())
            .collect();
        assert!(perms.contains(&"core:default"));
        assert!(perms.contains(&"core:event:default"));
        assert!(perms.contains(&"core:window:allow-hide"));
        assert!(perms.contains(&"core:window:allow-is-visible"));
        assert!(perms.contains(&"core:window:allow-set-focus"));
        assert!(perms.contains(&"core:window:allow-set-size"));
        assert!(perms.contains(&"positioner:default"));
        assert!(!perms.contains(&"opener:default"));
        assert!(!perms.contains(&"core:tray:default"));
    }
}
