// SPDX-License-Identifier: GPL-3.0-only

//! Portable stereo-frame contract used to test the CPU-side frame path without
//! Metal, VideoToolbox, or a connected headset.

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum FrameError {
    EmptyDimensions,
    RowStrideTooSmall,
    BufferTooSmall,
    EyeDimensionsMismatch,
    OutputDimensionsOverflow,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct EyeFrame {
    pub width: u32,
    pub height: u32,
    pub bytes_per_row: usize,
    /// BGRA8 pixels. Row padding is permitted and removed during composition.
    pub pixels: Vec<u8>,
}

impl EyeFrame {
    pub fn new(
        width: u32,
        height: u32,
        bytes_per_row: usize,
        pixels: Vec<u8>,
    ) -> Result<Self, FrameError> {
        if width == 0 || height == 0 {
            return Err(FrameError::EmptyDimensions);
        }
        let minimum_row = (width as usize)
            .checked_mul(4)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        if bytes_per_row < minimum_row {
            return Err(FrameError::RowStrideTooSmall);
        }
        let required = bytes_per_row
            .checked_mul(height as usize)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        if pixels.len() < required {
            return Err(FrameError::BufferTooSmall);
        }
        Ok(Self {
            width,
            height,
            bytes_per_row,
            pixels,
        })
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct StereoFrame {
    pub sequence: u64,
    pub presentation_time_ns: u64,
    pub left: EyeFrame,
    pub right: EyeFrame,
}

impl StereoFrame {
    pub fn new(
        sequence: u64,
        presentation_time_ns: u64,
        left: EyeFrame,
        right: EyeFrame,
    ) -> Result<Self, FrameError> {
        if left.width != right.width || left.height != right.height {
            return Err(FrameError::EyeDimensionsMismatch);
        }
        left.width
            .checked_mul(2)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        Ok(Self {
            sequence,
            presentation_time_ns,
            left,
            right,
        })
    }

    /// Deterministic BGRA8 side-by-side reference composition for tests and
    /// non-GPU tooling. The production iOS path uses the Metal compositor.
    pub fn compose_side_by_side(&self) -> Result<EncodedFrameInput, FrameError> {
        let output_width = self
            .left
            .width
            .checked_mul(2)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        let row_bytes = (output_width as usize)
            .checked_mul(4)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        let output_len = row_bytes
            .checked_mul(self.left.height as usize)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        let eye_row_bytes = (self.left.width as usize)
            .checked_mul(4)
            .ok_or(FrameError::OutputDimensionsOverflow)?;
        let mut pixels = vec![0; output_len];

        for row in 0..self.left.height as usize {
            let left_start = row * self.left.bytes_per_row;
            let right_start = row * self.right.bytes_per_row;
            let output_start = row * row_bytes;
            pixels[output_start..output_start + eye_row_bytes]
                .copy_from_slice(&self.left.pixels[left_start..left_start + eye_row_bytes]);
            pixels[output_start + eye_row_bytes..output_start + row_bytes]
                .copy_from_slice(&self.right.pixels[right_start..right_start + eye_row_bytes]);
        }

        Ok(EncodedFrameInput {
            sequence: self.sequence,
            presentation_time_ns: self.presentation_time_ns,
            width: output_width,
            height: self.left.height,
            bytes_per_row: row_bytes,
            pixels,
        })
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct EncodedFrameInput {
    pub sequence: u64,
    pub presentation_time_ns: u64,
    pub width: u32,
    pub height: u32,
    pub bytes_per_row: usize,
    pub pixels: Vec<u8>,
}

#[cfg(test)]
mod tests {
    use super::{EyeFrame, FrameError, StereoFrame};

    fn eye(width: u32, height: u32, stride: usize, fill: u8) -> EyeFrame {
        EyeFrame::new(width, height, stride, vec![fill; stride * height as usize]).unwrap()
    }

    #[test]
    fn composes_left_then_right_pixels_into_bgra_side_by_side_frame() {
        let frame = StereoFrame::new(9, 1234, eye(1, 1, 4, 0x11), eye(1, 1, 4, 0x22)).unwrap();
        let output = frame.compose_side_by_side().unwrap();
        assert_eq!(
            (output.width, output.height, output.bytes_per_row),
            (2, 1, 8)
        );
        assert_eq!(output.sequence, 9);
        assert_eq!(output.presentation_time_ns, 1234);
        assert_eq!(
            output.pixels,
            [0x11; 4].into_iter().chain([0x22; 4]).collect::<Vec<_>>()
        );
    }

    #[test]
    fn strips_input_row_padding_during_composition() {
        let left = EyeFrame::new(
            1,
            2,
            8,
            vec![1, 2, 3, 4, 99, 99, 99, 99, 5, 6, 7, 8, 99, 99, 99, 99],
        )
        .unwrap();
        let right = EyeFrame::new(
            1,
            2,
            8,
            vec![
                9, 10, 11, 12, 88, 88, 88, 88, 13, 14, 15, 16, 88, 88, 88, 88,
            ],
        )
        .unwrap();
        let output = StereoFrame::new(1, 2, left, right)
            .unwrap()
            .compose_side_by_side()
            .unwrap();
        assert_eq!(
            output.pixels,
            [1, 2, 3, 4, 9, 10, 11, 12, 5, 6, 7, 8, 13, 14, 15, 16]
        );
    }

    #[test]
    fn rejects_empty_dimensions() {
        assert_eq!(
            EyeFrame::new(0, 1, 0, vec![]),
            Err(FrameError::EmptyDimensions)
        );
    }

    #[test]
    fn rejects_stride_smaller_than_bgra_row() {
        assert_eq!(
            EyeFrame::new(2, 1, 7, vec![0; 7]),
            Err(FrameError::RowStrideTooSmall)
        );
    }

    #[test]
    fn rejects_truncated_pixel_buffer() {
        assert_eq!(
            EyeFrame::new(2, 2, 8, vec![0; 15]),
            Err(FrameError::BufferTooSmall)
        );
    }

    #[test]
    fn rejects_mismatched_eye_dimensions() {
        assert_eq!(
            StereoFrame::new(1, 0, eye(1, 1, 4, 0), eye(2, 1, 8, 0)),
            Err(FrameError::EyeDimensionsMismatch)
        );
    }
}
