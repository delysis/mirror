use crate::audio::Voice;
use std::path::{Path, PathBuf};

pub struct Cue {
    pub chapter: String,
    pub text: String,
    pub mode: String,
    seconds: f32,
    file: PathBuf,
}
impl Cue {
    fn parse(root: &Path, text: &str) -> Option<Self> {
        let columns: Vec<_> = text.split('\t').collect();
        let [chapter, _, words, ms, file, mode] = columns.as_slice() else {
            return None;
        };
        let stem = file.strip_suffix(".wav")?;
        if stem.len() != 32 || !stem.bytes().all(|v| v.is_ascii_hexdigit()) {
            return None;
        }
        let seconds = ms.parse::<u32>().ok()? as f32 / 1000.;
        let file = root.join("Alba").join(file);
        if !file.is_file() || seconds <= 0. {
            return None;
        }
        Some(Self {
            chapter: chapter.to_string(),
            text: words.to_string(),
            mode: mode.to_string(),
            seconds,
            file,
        })
    }
    pub fn plate(&self) -> usize {
        match self.chapter.as_str() {
            "Opening" | "Touch" | "Current" | "Heart" | "Breastplate" => 9,
            "Release" | "Soften" => 8,
            "Focus" | "Planes" | "Scan" | "Room" | "Center" => 6,
            "Thread" => 4,
            _ => 0,
        }
    }
}

#[derive(Default)]
pub struct Practice {
    cues: Vec<Cue>,
    starts: Vec<usize>,
    index: Option<usize>,
    elapsed: f32,
    voice: Option<Voice>,
    pub audible: bool,
}
impl Practice {
    pub fn load(root: &Path) -> Result<Self, String> {
        let content =
            std::fs::read_to_string(root.join("practice.tsv")).map_err(|e| e.to_string())?;
        let cues = content
            .lines()
            .map(|line| Cue::parse(root, line).ok_or("Invalid practice asset"))
            .collect::<Result<Vec<_>, _>>()?;
        let starts: Vec<_> = (0..cues.len())
            .filter(|&i| i == 0 || cues[i - 1].chapter != cues[i].chapter)
            .collect();
        if starts.len() != 14 || cues.len() != 99 {
            return Err("Incomplete practice assets".into());
        }
        Ok(Self {
            cues,
            starts,
            audible: true,
            ..Self::default()
        })
    }
    pub fn cue(&self) -> Option<&Cue> {
        self.index.and_then(|i| self.cues.get(i))
    }
    pub fn phase(&self) -> f32 {
        self.cue()
            .map_or(0., |cue| (self.elapsed / cue.seconds).clamp(0., 1.))
    }
    pub fn stop(&mut self) {
        self.index = None;
        self.voice = None;
        self.elapsed = 0.;
    }
    pub fn pause(&mut self, paused: bool) {
        if let Some(v) = &mut self.voice {
            v.pause(paused)
        }
    }
    pub fn toggle_voice(&mut self) {
        self.audible = !self.audible;
        if !self.audible {
            self.voice = None
        } else if let Some(i) = self.index {
            self.play(i)
        }
    }
    fn speak(&mut self, i: usize) -> Result<(), String> {
        if self.voice.is_none() {
            self.voice = Some(Voice::open()?)
        }
        self.voice.as_mut().unwrap().play(&self.cues[i].file)
    }
    fn play(&mut self, i: usize) {
        self.elapsed = 0.;
        if i >= self.cues.len() {
            self.stop();
            return;
        }
        self.index = Some(i);
        if self.audible
            && let Err(e) = self.speak(i)
        {
            self.voice = None;
            self.audible = false;
            eprintln!("Narration unavailable: {e}");
        }
    }
    pub fn chapter(&mut self, direction: i32) {
        if self.starts.is_empty() {
            return;
        }
        let n = self
            .starts
            .partition_point(|&start| start <= self.index.unwrap_or(0)) as i32
            - 1;
        let i = (n + direction).rem_euclid(self.starts.len() as i32) as usize;
        self.play(self.starts[i])
    }
    pub fn step(&mut self, forward: bool) {
        if let Some(i) = self.index {
            let next = if forward { i + 1 } else { i.saturating_sub(1) };
            if self
                .cues
                .get(next)
                .is_some_and(|v| v.chapter == self.cues[i].chapter)
            {
                self.play(next)
            } else if forward {
                self.stop()
            } else {
                self.play(i)
            }
        }
    }
    pub fn advance(&mut self, dt: f32) {
        self.elapsed += dt;
        if self.cue().is_some_and(|c| self.elapsed >= c.seconds) {
            self.step(true)
        }
    }
    pub fn test(&mut self) -> Result<(), String> {
        self.audible = false;
        let mut seen = 0;
        for start in self.starts.clone() {
            self.play(start);
            while self.cue().is_some() {
                seen += 1;
                self.advance(1000.);
            }
        }
        if seen != 99 || self.voice.is_some() {
            return Err("Practice transport".into());
        }
        self.audible = true;
        Ok(())
    }
}

// Atlas-space section in millimetres. A zero normal leaves the plate uncut.
pub fn section(mode: &str, t: f32) -> ([f32; 4], f32) {
    let u = 2. * t - 1.;
    match mode {
        "up" | "down" => (
            [
                0.,
                0.,
                1.,
                780. + u * if mode == "up" { 850. } else { -850. },
            ],
            46.,
        ),
        "posterior" | "anterior" => (
            [
                0.,
                1.,
                0.,
                -94. + u * if mode == "posterior" { 126. } else { -126. },
            ],
            20.,
        ),
        "leftward" | "rightward" => (
            [
                1.,
                0.,
                0.,
                u * if mode == "leftward" { 320. } else { -320. },
            ],
            32.,
        ),
        "turn" => {
            let (s, c) = (u * std::f32::consts::PI).sin_cos();
            ([s, c, 0., -94. * c], 29.)
        }
        "volume" => ([0., 1., 0., -94.], 29. + 425. * t),
        _ => ([0.; 4], 0.),
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reverse_scan() {
        for i in 0..=100 {
            let t = i as f32 / 100.;
            for (a, b) in [
                ("up", "down"),
                ("leftward", "rightward"),
                ("posterior", "anterior"),
            ] {
                assert!((section(a, t).0[3] - section(b, 1. - t).0[3]).abs() < 0.001);
            }
        }
    }
}
