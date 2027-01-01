//! H.264 movies in an MP4 file: writing them as frames arrive, and reading
//! back the ones this app wrote.

use crate::shot::Shot;
use muxide::api::{Muxer, MuxerBuilder, VideoCodec};
use openh264::OpenH264API;
use openh264::decoder::Decoder;
use openh264::encoder::{BitRate, Encoder, EncoderConfig, FrameRate, IntraFramePeriod, RateControlMode, UsageType};
use openh264::formats::{RgbaSliceU8, YUVBuffer, YUVSource};
use std::fs::File;
use std::io::BufWriter;
use std::path::{Path, PathBuf};

pub struct MovieWriter {
    encoder: Encoder,
    muxer: Muxer<BufWriter<File>>,
    width: u32,
    height: u32,
    last: f64,
}

/// The nearest even size: H.264 has no odd ones.
pub fn even(side: u32) -> u32 {
    (side & !1).max(2)
}

/// Bits a second for a picture of this size: text stays sharp at 0.12 a pixel.
fn bits(width: u32, height: u32, fps: u32, quality: f64) -> u32 {
    let pixels = width as f64 * height as f64 * fps as f64;
    (pixels * 0.12 * quality).clamp(200_000.0, 60_000_000.0) as u32
}

impl MovieWriter {
    pub fn new(path: &Path, width: u32, height: u32, fps: u32, quality: f64) -> Result<MovieWriter, String> {
        let (width, height) = (even(width), even(height));
        let config = EncoderConfig::new()
            .usage_type(UsageType::ScreenContentRealTime)
            .rate_control_mode(RateControlMode::Bitrate)
            .bitrate(BitRate::from_bps(bits(width, height, fps, quality)))
            .max_frame_rate(FrameRate::from_hz(fps as f32))
            .intra_frame_period(IntraFramePeriod::from_num_frames(fps * 2))
            .adaptive_quantization(false)
            .background_detection(false)
            .skip_frames(false);
        let refused = |_| crate::strings::text("error.movieSizeUnsupported");
        let encoder = Encoder::with_api_config(OpenH264API::from_source(), config).map_err(refused)?;
        let file = BufWriter::new(File::create(path).map_err(|e| e.to_string())?);
        let muxer = MuxerBuilder::new(file).video(VideoCodec::H264, width, height, fps as f64).with_fast_start(true).build().map_err(|e| e.to_string())?;
        Ok(MovieWriter { encoder, muxer, width, height, last: -1.0 })
    }

    /// `time` is in seconds from the movie's start.
    pub fn push(&mut self, shot: &Shot, time: f64) -> Result<(), String> {
        if time <= self.last {
            return Ok(());
        }
        let shot = shot.sized(self.width, self.height);
        let yuv = YUVBuffer::from_rgba8_source(RgbaSliceU8::new(&shot.rgba, (self.width as usize, self.height as usize)));
        let frame = self.encoder.encode(&yuv).map_err(|e| e.to_string())?;
        let is_key = matches!(frame.frame_type(), openh264::encoder::FrameType::IDR | openh264::encoder::FrameType::I);
        let bytes = frame.to_vec();
        if bytes.is_empty() {
            return Ok(());
        }
        self.muxer.write_video(time, &bytes, is_key).map_err(|e| e.to_string())?;
        self.last = time;
        Ok(())
    }

    pub fn finish(self) -> Result<(), String> {
        self.muxer.finish().map_err(|e| e.to_string())
    }
}

/// A movie opened for reading, a frame at a time.
pub struct Movie {
    pub path: PathBuf,
    pub width: u32,
    pub height: u32,
    pub duration: f64,
    samples: Vec<Sample>,
    headers: Vec<u8>,
    decoder: Decoder,
    /// The sample decoded last, and its picture.
    at: Option<(usize, Shot)>,
}

struct Sample {
    time: f64,
    is_key: bool,
    data: Vec<u8>,
}

/// Length-prefixed units as a stream with start codes.
fn with_start_codes(mut data: &[u8]) -> Vec<u8> {
    let mut stream = Vec::with_capacity(data.len() + 16);
    while let Some((length, rest)) = data.split_first_chunk::<4>() {
        let length = (u32::from_be_bytes(*length) as usize).min(rest.len());
        stream.extend_from_slice(&[0, 0, 0, 1]);
        stream.extend_from_slice(&rest[..length]);
        data = &rest[length..];
    }
    stream
}

impl Movie {
    pub fn open(path: &Path) -> Result<Movie, String> {
        let text = |e: mp4::Error| e.to_string();
        let file = File::open(path).map_err(|e| e.to_string())?;
        let size = file.metadata().map_err(|e| e.to_string())?.len();
        let mut reader = mp4::Mp4Reader::read_header(std::io::BufReader::new(file), size).map_err(text)?;
        let track = reader.tracks().values().find(|t| t.media_type().is_ok_and(|m| m == mp4::MediaType::H264)).ok_or("no H.264 video in it")?;
        let (id, scale, count) = (track.track_id(), track.timescale() as f64, track.sample_count());
        let (width, height) = (track.width() as u32, track.height() as u32);
        let mut headers = vec![0, 0, 0, 1];
        headers.extend_from_slice(track.sequence_parameter_set().map_err(text)?);
        headers.extend_from_slice(&[0, 0, 0, 1]);
        headers.extend_from_slice(track.picture_parameter_set().map_err(text)?);
        let mut samples = Vec::with_capacity(count as usize);
        let mut duration = 0f64;
        for index in 1..=count {
            let Some(sample) = reader.read_sample(id, index).map_err(text)? else { continue };
            let time = sample.start_time as f64 / scale;
            duration = duration.max(time + sample.duration as f64 / scale);
            samples.push(Sample { time, is_key: sample.is_sync, data: with_start_codes(&sample.bytes) });
        }
        if samples.is_empty() {
            return Err("no pictures in it".into());
        }
        let decoder = Decoder::new().map_err(|e| e.to_string())?;
        Ok(Movie { path: path.into(), width, height, duration, samples, headers, decoder, at: None })
    }

    fn index_at(&self, time: f64) -> usize {
        self.samples.partition_point(|s| s.time <= time + 1e-6).saturating_sub(1)
    }

    /// The picture shown at `time`.
    pub fn frame(&mut self, time: f64) -> Result<Shot, String> {
        self.picture(self.index_at(time))
    }

    fn picture(&mut self, index: usize) -> Result<Shot, String> {
        let from = match &self.at {
            Some((at, shot)) if *at == index => return Ok(shot.clone()),
            Some((at, _)) if *at < index && !self.samples[at + 1..=index].iter().any(|s| s.is_key) => at + 1,
            _ => self.samples[..=index].iter().rposition(|s| s.is_key).unwrap_or(0),
        };
        for i in from..=index {
            let mut data = if self.samples[i].is_key { self.headers.clone() } else { vec![] };
            data.extend_from_slice(&self.samples[i].data);
            let decoded = self.decoder.decode(&data).map_err(|e| e.to_string())?;
            if let Some(yuv) = decoded {
                let (w, h) = yuv.dimensions();
                // Only the last is wanted, but every one has to be decoded.
                if i == index {
                    let mut rgba = vec![255; w * h * 4];
                    yuv.write_rgba8(&mut rgba);
                    self.at = Some((i, Shot { rgba, width: w as u32, height: h as u32, scale: 1.0 }));
                }
            }
        }
        match &self.at {
            Some((at, shot)) if *at == index => Ok(shot.clone()),
            _ => Err("a picture could not be decoded".into()),
        }
    }

    /// Writes the part between `start` and `end` anew.
    pub fn export(&mut self, path: &Path, range: (f64, f64), size: (u32, u32), quality: f64, progress: impl Fn(f64)) -> Result<f64, String> {
        let (first, last) = (self.index_at(range.0), self.index_at((range.1 - 1e-3).max(range.0)));
        let fps = (self.samples.len() as f64 / self.duration.max(0.1)).round().clamp(5.0, 60.0) as u32;
        let mut writer = MovieWriter::new(path, size.0, size.1, fps, quality)?;
        for index in first..=last {
            let time = (self.samples[index].time - range.0).max(0.0);
            writer.push(&self.picture(index)?, time)?;
            progress((index - first + 1) as f64 / (last - first + 1) as f64);
        }
        writer.finish()?;
        Ok(range.1 - range.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain(value: u8) -> Shot {
        Shot { rgba: [value, value, value, 255].repeat(64 * 48), width: 64, height: 48, scale: 1.0 }
    }

    fn movie(folder: &Path) -> PathBuf {
        let path = folder.join("a.mp4");
        let mut writer = MovieWriter::new(&path, 64, 48, 10, 1.0).unwrap();
        for i in 0..30 {
            writer.push(&plain(20 + i * 7), i as f64 / 10.0).unwrap();
        }
        writer.finish().unwrap();
        path
    }

    fn near(shot: &Shot, value: i32) -> bool {
        (shot.rgba[(24 * 64 + 32) * 4] as i32 - value).abs() < 14
    }

    #[test]
    fn a_movie_is_written_and_read_back_in_any_order() {
        let folder = tempfile::tempdir().unwrap();
        let mut movie = Movie::open(&movie(folder.path())).unwrap();
        assert_eq!((movie.width, movie.height), (64, 48));
        assert!((movie.duration - 3.0).abs() < 0.2, "{}", movie.duration);
        for i in [0, 25, 7, 8, 29] {
            assert!(near(&movie.frame(i as f64 / 10.0).unwrap(), 20 + i * 7), "frame {i}");
        }
    }

    #[test]
    fn a_part_is_cut_out() {
        let folder = tempfile::tempdir().unwrap();
        let mut whole = Movie::open(&movie(folder.path())).unwrap();
        let path = folder.path().join("b.mp4");
        whole.export(&path, (1.0, 2.0), (32, 24), 1.0, |_| {}).unwrap();
        let mut part = Movie::open(&path).unwrap();
        assert_eq!((part.width, part.height), (32, 24));
        assert!((part.duration - 1.0).abs() < 0.2, "{}", part.duration);
        assert!((part.frame(0.0).unwrap().rgba[(12 * 32 + 16) * 4] as i32 - 90).abs() < 14);
    }
}
