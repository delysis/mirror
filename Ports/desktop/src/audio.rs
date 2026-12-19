use crate::pose::error;
use sdl3_sys::everything::*;
use std::{ffi::CString, path::Path, ptr::NonNull};

/// One playback queue for the stock narration. SDL resamples to the device rate.
pub struct Voice(NonNull<SDL_AudioStream>);

const FORMAT: SDL_AudioSpec = SDL_AudioSpec {
    format: SDL_AUDIO_S16LE,
    channels: 1,
    freq: 24_000,
};

impl Voice {
    pub fn open() -> Result<Self, String> {
        // The stream owns its paused playback device. No callback or recording
        // device is installed. Balance this subsystem reference even on failure.
        unsafe {
            if !SDL_InitSubSystem(SDL_INIT_AUDIO) {
                return Err(error());
            }
            let stream = SDL_OpenAudioDeviceStream(
                SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
                &FORMAT,
                None,
                std::ptr::null_mut(),
            );
            match NonNull::new(stream) {
                Some(stream) => Ok(Self(stream)),
                None => {
                    let reason = error();
                    SDL_QuitSubSystem(SDL_INIT_AUDIO);
                    Err(reason)
                }
            }
        }
    }

    /// Replace any old cue, even when the new file is missing or invalid.
    /// A successful play always starts at the beginning, unpaused.
    pub fn play(&mut self, path: &Path) -> Result<(), String> {
        self.clear()?;
        let name = CString::new(path.to_str().ok_or("Invalid narration path")?)
            .map_err(|_| "Invalid narration path")?;
        let mut format = SDL_AudioSpec::default();
        let mut data = std::ptr::null_mut();
        let mut bytes = 0;
        let stream = self.0.as_ptr();
        // SDL_LoadWAV owns the allocation until success. PutAudioStreamData
        // copies synchronously, so release the buffer before starting output.
        unsafe {
            if !SDL_LoadWAV(name.as_ptr(), &mut format, &mut data, &mut bytes) {
                return Err(error());
            }
            let queued =
                if format != FORMAT || bytes == 0 || bytes % 2 != 0 || bytes > i32::MAX as u32 {
                    Err("Expected 24 kHz mono 16-bit PCM narration".into())
                } else if !SDL_PutAudioStreamData(stream, data.cast(), bytes as i32) {
                    Err(error())
                } else {
                    Ok(())
                };
            SDL_free(data.cast());
            queued?;
            if !SDL_FlushAudioStream(stream) || !SDL_ResumeAudioStreamDevice(stream) {
                let reason = error();
                self.stop();
                return Err(reason);
            }
        }
        Ok(())
    }

    pub fn pause(&mut self, paused: bool) {
        // Only our logical playback device is affected. Keep queued samples.
        unsafe {
            if paused {
                SDL_PauseAudioStreamDevice(self.0.as_ptr());
            } else {
                SDL_ResumeAudioStreamDevice(self.0.as_ptr());
            }
        }
    }

    fn clear(&mut self) -> Result<(), String> {
        let stream = self.0.as_ptr();
        // Pause before clearing so a replacement cannot overlap the old cue.
        unsafe {
            if !SDL_PauseAudioStreamDevice(stream) || !SDL_ClearAudioStream(stream) {
                return Err(error());
            }
        }
        Ok(())
    }

    pub fn stop(&mut self) {
        let _ = self.clear();
    }
}

impl Drop for Voice {
    fn drop(&mut self) {
        // Destroying a device stream also closes its logical audio device.
        unsafe {
            SDL_DestroyAudioStream(self.0.as_ptr());
            SDL_QuitSubSystem(SDL_INIT_AUDIO);
        }
    }
}
