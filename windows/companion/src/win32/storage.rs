use std::{
    env, fs,
    io::{self, ErrorKind, Write},
    path::PathBuf,
    slice,
};

use windows::{
    Win32::{
        Foundation::{HLOCAL, LocalFree},
        Security::Cryptography::{
            CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData, CryptUnprotectData,
        },
    },
    core::w,
};
use zeroize::Zeroize;

use crate::store::Storage;

/// Keeps the paired phones in `%APPDATA%\MacRemote`, encrypted by Windows so that only this
/// person on this PC can read them.
pub struct Folder {
    path: PathBuf,
}

impl Folder {
    pub fn new() -> io::Result<Self> {
        let settings = env::var_os("APPDATA").ok_or(ErrorKind::NotFound)?;
        Ok(Self {
            path: PathBuf::from(settings).join("MacRemote"),
        })
    }

    pub fn is_empty(&self) -> io::Result<bool> {
        Ok(!self.file().try_exists()?)
    }

    fn file(&self) -> PathBuf {
        self.path.join("companion.dat")
    }
}

impl Storage for Folder {
    fn load(&mut self) -> io::Result<Option<Vec<u8>>> {
        match fs::read(self.file()) {
            Ok(content) => decrypt(&content).map(Some),
            Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
            Err(error) => Err(error),
        }
    }

    fn save(&mut self, content: &[u8]) -> io::Result<()> {
        let content = encrypt(content)?;
        fs::create_dir_all(&self.path)?;
        // Replaces the old file only when the new one is complete.
        let new = self.path.join("companion.new");
        let mut file = fs::File::create(&new)?;
        file.write_all(&content)?;
        file.sync_all()?;
        drop(file);
        fs::rename(new, self.file())
    }
}

fn encrypt(content: &[u8]) -> io::Result<Vec<u8>> {
    let content = blob(content)?;
    let mut result = CRYPT_INTEGER_BLOB::default();
    // SAFETY: `content` stays valid during the call, and Windows only reads it.
    unsafe {
        CryptProtectData(
            &content,
            w!("MacRemote"),
            None,
            None,
            None,
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut result,
        )?;
    }
    // SAFETY: The call succeeded, so `result` is a new blob that is ours.
    Ok(unsafe { take(result) })
}

fn decrypt(content: &[u8]) -> io::Result<Vec<u8>> {
    let content = blob(content)?;
    let mut result = CRYPT_INTEGER_BLOB::default();
    // SAFETY: `content` stays valid during the call, and Windows only reads it.
    unsafe {
        CryptUnprotectData(
            &content,
            None,
            None,
            None,
            None,
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut result,
        )?;
    }
    // SAFETY: The call succeeded, so `result` is a new blob that is ours.
    Ok(unsafe { take(result) })
}

/// Only valid as long as `content` is.
fn blob(content: &[u8]) -> io::Result<CRYPT_INTEGER_BLOB> {
    Ok(CRYPT_INTEGER_BLOB {
        cbData: content
            .len()
            .try_into()
            .map_err(|_| ErrorKind::FileTooLarge)?,
        pbData: content.as_ptr().cast_mut(),
    })
}

/// Copies what Windows returned, then wipes and frees it.
///
/// # Safety
///
/// `blob` must come from a call that has succeeded, and must not be used after this.
unsafe fn take(blob: CRYPT_INTEGER_BLOB) -> Vec<u8> {
    if blob.pbData.is_null() {
        return vec![];
    }
    // SAFETY: Windows returned that many bytes, and nobody else uses them.
    let content = unsafe { slice::from_raw_parts_mut(blob.pbData, blob.cbData as usize) };
    let copy = content.to_vec();
    content.zeroize();
    // SAFETY: Windows allocated it with `LocalAlloc`, and it isn't used any more.
    unsafe { LocalFree(Some(HLOCAL(blob.pbData.cast()))) };
    copy
}
