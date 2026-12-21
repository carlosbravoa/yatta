//! Handing the keyboard over and back around the quick-add popup.
//!
//! Elsewhere focus belongs to a window, and a new one gets it. On macOS it
//! belongs to an application first: a window opened by one that is not in
//! front appears without the caret, and closing it leaves yatta in front
//! rather than whatever the user was typing in.

use objc2_app_kit::{NSApplicationActivationOptions, NSRunningApplication, NSWorkspace};
use std::sync::atomic::{AtomicI32, Ordering};

/// The application the popup interrupted; 0 when that was yatta itself.
static INTERRUPTED: AtomicI32 = AtomicI32::new(0);

/// Call before the popup takes focus.
pub fn remember_front_app() {
    let pid = NSWorkspace::sharedWorkspace()
        .frontmostApplication()
        .map(|app| app.processIdentifier())
        .filter(|pid| *pid != std::process::id() as i32)
        .unwrap_or(0);
    INTERRUPTED.store(pid, Ordering::Relaxed);
}

/// Call once the popup is done. Does nothing if yatta was already in front.
pub fn return_to_front_app() {
    let pid = INTERRUPTED.swap(0, Ordering::Relaxed);
    if pid == 0 {
        return;
    }
    if let Some(app) = NSRunningApplication::runningApplicationWithProcessIdentifier(pid) {
        app.activateWithOptions(NSApplicationActivationOptions::empty());
    }
}
