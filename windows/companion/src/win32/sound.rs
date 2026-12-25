use std::ptr;

use windows::{
    Win32::{
        Devices::FunctionDiscovery::PKEY_Device_FriendlyName,
        Media::Audio::{
            Endpoints::IAudioEndpointVolume, IMMDevice, IMMDeviceEnumerator, MMDeviceEnumerator,
            eMultimedia, eRender,
        },
        System::Com::{CLSCTX_ALL, CoCreateInstance, STGM_READ},
    },
    core::Result,
};

use crate::computer::Sound;

// Every call asks for the output again, because the person can switch it at any time. They
// need COM, which `app` starts for the server's thread.

/// The output that plays right now.
pub fn current() -> Option<Sound> {
    let output = output().ok()?;
    let volume = volume_of(&output);
    let read = volume.and_then(|volume| {
        // SAFETY: Only asks.
        unsafe { Ok((volume.GetMasterVolumeLevelScalar()?, volume.GetMute()?)) }
    });
    let (level, is_muted) = match read {
        Ok((level, is_muted)) => (Some(level.into()), is_muted.as_bool()),
        Err(_) => (None, false),
    };
    Some(Sound {
        device: name(&output).ok().filter(|name| !name.is_empty()),
        level,
        is_muted,
        is_adjustable: level.is_some(),
    })
}

pub fn set_volume(level: f64) -> Result<()> {
    let volume = volume_of(&output()?)?;
    // SAFETY: The level is from 0 to 1, and nobody needs to know who changed it.
    unsafe { volume.SetMasterVolumeLevelScalar(level.clamp(0.0, 1.0) as f32, ptr::null()) }
}

pub fn set_muted(muted: bool) -> Result<()> {
    let volume = volume_of(&output()?)?;
    // SAFETY: Nobody needs to know who changed it.
    unsafe { volume.SetMute(muted, ptr::null()) }
}

fn output() -> Result<IMMDevice> {
    // SAFETY: COM runs on this thread. Without it, this fails.
    unsafe {
        let outputs: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        outputs.GetDefaultAudioEndpoint(eRender, eMultimedia)
    }
}

fn volume_of(output: &IMMDevice) -> Result<IAudioEndpointVolume> {
    // SAFETY: It takes no options.
    unsafe { output.Activate(CLSCTX_ALL, None) }
}

/// Like `Speakers (Realtek Audio)`.
fn name(output: &IMMDevice) -> Result<String> {
    // SAFETY: Only asks.
    let name = unsafe {
        output
            .OpenPropertyStore(STGM_READ)?
            .GetValue(&PKEY_Device_FriendlyName)?
    };
    Ok(name.to_string())
}
