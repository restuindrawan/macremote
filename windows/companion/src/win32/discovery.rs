use std::{
    ffi::c_void,
    ptr,
    sync::{Condvar, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use windows::{
    Win32::{
        Foundation::DNS_REQUEST_PENDING,
        NetworkManagement::Dns::{
            DNS_SERVICE_INSTANCE, DNS_SERVICE_REGISTER_REQUEST, DnsServiceConstructInstance,
            DnsServiceDeRegister, DnsServiceFreeInstance, DnsServiceRegister,
        },
    },
    core::{PCWSTR, w},
};

use super::wide;
use crate::win32_parts::service_label;

const KIND: &str = "_macremote._tcp.local";

/// Tells phones on the same network where the companion is, until it's withdrawn. Windows
/// also ends it with the app.
pub struct Announcement(&'static Registration);

/// Windows uses this until its last callback, and doesn't say which one that is. So it stays
/// for good: that is a few hundred bytes for every time the PC changes its network.
struct Registration {
    request: DNS_SERVICE_REGISTER_REQUEST,
    progress: Mutex<Progress>,
    changed: Condvar,
}

// SAFETY: Nobody changes the request after it's made, and the rest is made for threads.
unsafe impl Sync for Registration {}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Progress {
    Working,
    Done,
    Failed,
}

impl Announcement {
    /// Returns before phones can see it.
    pub fn start(name: &str, host: &str, computer_id: &str, port: u16) -> Option<Self> {
        let service = wide(&format!("{}.{KIND}", service_label(name)));
        let host = wide(&format!("{host}.local"));
        let computer_id = wide(computer_id);
        let keys = [w!("id"), w!("v")];
        let values = [PCWSTR(computer_id.as_ptr()), w!("1")];
        // SAFETY: Windows copies all of it. Both lists have as many items as it's told.
        let instance = unsafe {
            DnsServiceConstructInstance(
                PCWSTR(service.as_ptr()),
                PCWSTR(host.as_ptr()),
                None,
                None,
                port,
                0,
                0,
                keys.len() as u32,
                keys.as_ptr(),
                values.as_ptr(),
            )
        };
        if instance.is_null() {
            return None;
        }

        let registration = Box::leak(Box::new(Registration {
            request: DNS_SERVICE_REGISTER_REQUEST {
                Version: 1,
                // On every network the PC is in.
                InterfaceIndex: 0,
                pServiceInstance: instance,
                pRegisterCompletionCallback: Some(finished),
                ..Default::default()
            },
            progress: Mutex::new(Progress::Working),
            changed: Condvar::new(),
        }));
        // The callback gets the address of what it belongs to.
        registration.request.pQueryContext = (&raw mut *registration).cast();
        let announcement = Self(registration);
        // SAFETY: The request stays for good.
        let status = unsafe { DnsServiceRegister(&announcement.0.request, None) };
        (status == DNS_REQUEST_PENDING as u32).then_some(announcement)
    }

    pub fn has_failed(&self) -> bool {
        *self.0.progress() == Progress::Failed
    }

    /// Lets phones know that it's over, and waits a moment for that.
    pub fn withdraw(self, patience: Duration) {
        let registration = self.0;
        if self.has_failed() {
            return;
        }
        let progress = registration.progress();
        let (mut progress, _) = registration.wait(progress, patience);
        *progress = Progress::Working;
        drop(progress);
        // SAFETY: The request stays for good, and it's the one that was registered.
        let status = unsafe { DnsServiceDeRegister(&registration.request, None) };
        if status == DNS_REQUEST_PENDING as u32 {
            drop(registration.wait(registration.progress(), patience));
        }
    }
}

impl Registration {
    fn progress(&self) -> MutexGuard<'_, Progress> {
        self.progress.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn wait<'a>(
        &self,
        progress: MutexGuard<'a, Progress>,
        patience: Duration,
    ) -> (MutexGuard<'a, Progress>, bool) {
        let is_working = |progress: &mut Progress| *progress == Progress::Working;
        let (progress, result) = self
            .changed
            .wait_timeout_while(progress, patience, is_working)
            .unwrap_or_else(PoisonError::into_inner);
        (progress, !result.timed_out())
    }
}

/// Windows calls this from a thread of its own when registering or withdrawing is over.
unsafe extern "system" fn finished(
    status: u32,
    registration: *const c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    // SAFETY: `Announcement::start` passed it, and it stays for good. The instance is a copy
    // that Windows leaves to us.
    unsafe {
        if let Some(registration) = registration.cast::<Registration>().as_ref() {
            *registration.progress() = if status == 0 {
                Progress::Done
            } else {
                Progress::Failed
            };
            registration.changed.notify_all();
        }
        if !ptr::eq(instance, ptr::null()) {
            DnsServiceFreeInstance(instance);
        }
    }
}
