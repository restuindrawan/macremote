use windows::{
    Win32::{
        Foundation::{CloseHandle, HANDLE, HWND},
        Security::{
            GetSidSubAuthority, GetSidSubAuthorityCount, GetTokenInformation,
            TOKEN_MANDATORY_LABEL, TOKEN_QUERY, TokenIntegrityLevel,
        },
        System::Threading::{
            GetCurrentProcessId, OpenProcess, OpenProcessToken, PROCESS_NAME_WIN32,
            PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW,
        },
        UI::WindowsAndMessaging::GetWindowThreadProcessId,
    },
    core::{PWSTR, Result},
};

/// A running program.
pub struct Process(Handle);

struct Handle(HANDLE);

impl Drop for Handle {
    fn drop(&mut self) {
        // SAFETY: It's ours, and nothing uses it any more.
        let _ = unsafe { CloseHandle(self.0) };
    }
}

pub fn own_id() -> u32 {
    // SAFETY: Always works.
    unsafe { GetCurrentProcessId() }
}

/// The number of the program that shows this window.
pub fn id_of(window: HWND) -> Option<u32> {
    let mut id = 0;
    // SAFETY: Windows checks the handle and leaves 0 when the window is gone.
    unsafe { GetWindowThreadProcessId(window, Some(&mut id)) };
    (id != 0).then_some(id)
}

impl Process {
    pub fn open(id: u32) -> Result<Self> {
        // SAFETY: Only asks for a handle.
        let handle = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, id)? };
        Ok(Self(Handle(handle)))
    }

    /// Where its .exe is.
    pub fn path(&self) -> Result<String> {
        let mut path = vec![0; 32 * 1024];
        let mut length = path.len() as u32;
        // SAFETY: `length` is the size of the buffer. Windows sets it to the path's length.
        unsafe {
            QueryFullProcessImageNameW(
                self.0.0,
                PROCESS_NAME_WIN32,
                PWSTR(path.as_mut_ptr()),
                &mut length,
            )?;
        }
        path.truncate(length as usize);
        Ok(String::from_utf16_lossy(&path))
    }

    /// How much Windows trusts it. A program can't press keys in one with a higher level.
    pub fn level(&self) -> Result<u32> {
        let mut token = HANDLE::default();
        // SAFETY: `token` receives a new handle.
        unsafe { OpenProcessToken(self.0.0, TOKEN_QUERY, &mut token)? };
        let token = Handle(token);

        // Room for the label and the identifier it points to, aligned for both.
        let mut buffer = [0_u64; 16];
        let mut length = 0;
        // SAFETY: Windows writes no more than the buffer's size. After success, it starts
        // with a label that points to an identifier inside the same buffer.
        unsafe {
            GetTokenInformation(
                token.0,
                TokenIntegrityLevel,
                Some(buffer.as_mut_ptr().cast()),
                size_of_val(&buffer) as u32,
                &mut length,
            )?;
            let label = &*buffer.as_ptr().cast::<TOKEN_MANDATORY_LABEL>();
            let count = *GetSidSubAuthorityCount(label.Label.Sid);
            // The last part is the level.
            Ok(*GetSidSubAuthority(
                label.Label.Sid,
                u32::from(count).saturating_sub(1),
            ))
        }
    }
}
