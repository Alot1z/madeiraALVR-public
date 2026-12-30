// SPDX-License-Identifier: GPL-3.0-only

//! ALVR wire-contract adapter. This implements the pinned stream identifiers,
//! the 14-byte UDP shard prefix and the 18-byte TCP shard prefix. It is not a
//! socket, handshake, bincode, or full ALVR implementation.

pub const CONTROL_STREAM_ID: u16 = 0;
pub const VIDEO_STREAM_ID: u16 = 1;
pub const AUDIO_STREAM_ID: u16 = 2;
pub const TRACKING_STREAM_ID: u16 = 3;
pub const HAPTICS_STREAM_ID: u16 = 4;
pub const STATISTICS_STREAM_ID: u16 = 5;
pub const SHARD_HEADER_LEN: usize = 14;
/// TCP shards append a little-endian u32 payload length after the common prefix.
pub const TCP_SHARD_HEADER_LEN: usize = SHARD_HEADER_LEN + 4;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(u16)]
pub enum AlvrStream {
    Control = CONTROL_STREAM_ID,
    Video = VIDEO_STREAM_ID,
    Audio = AUDIO_STREAM_ID,
    Tracking = TRACKING_STREAM_ID,
    Haptics = HAPTICS_STREAM_ID,
    Statistics = STATISTICS_STREAM_ID,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum AlvrTransport {
    Tcp,
    Udp,
}

/// Selects ALVR's requested transport, falling back to TCP when UDP could not
/// be negotiated, matching `SocketConnection` in the imported ALVR source.
pub fn select_transport(preferred: AlvrTransport, udp_available: bool) -> AlvrTransport {
    match (preferred, udp_available) {
        (AlvrTransport::Udp, false) => AlvrTransport::Tcp,
        (transport, _) => transport,
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct AlvrShardHeader {
    pub stream_id: u16,
    pub packet_index: u32,
    pub shards_count: u32,
    pub shard_index: u32,
}

/// ALVR's TCP framing adds the current shard's payload length to the common
/// stream/packet/shard prefix. UDP datagrams use `AlvrShardHeader` directly.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct AlvrTcpShardHeader {
    pub common: AlvrShardHeader,
    pub shard_payload_size: u32,
}

impl AlvrTcpShardHeader {
    pub fn encode(self) -> Result<[u8; TCP_SHARD_HEADER_LEN], &'static str> {
        let mut bytes = [0; TCP_SHARD_HEADER_LEN];
        bytes[..SHARD_HEADER_LEN].copy_from_slice(&self.common.encode()?);
        bytes[SHARD_HEADER_LEN..].copy_from_slice(&self.shard_payload_size.to_le_bytes());
        Ok(bytes)
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, &'static str> {
        if bytes.len() < TCP_SHARD_HEADER_LEN {
            return Err("truncated TCP shard header");
        }
        Ok(Self {
            common: AlvrShardHeader::decode(bytes)?,
            shard_payload_size: u32::from_le_bytes(
                bytes[SHARD_HEADER_LEN..TCP_SHARD_HEADER_LEN]
                    .try_into()
                    .unwrap(),
            ),
        })
    }
}

/// Splits a serialized ALVR stream payload into TCP shards. `max_packet_size`
/// includes the 18-byte TCP shard prefix, matching `sockets::tcp::send`.
pub fn shard_tcp_payload(
    stream: AlvrStream,
    packet_index: u32,
    payload: &[u8],
    max_packet_size: usize,
) -> Result<Vec<Vec<u8>>, &'static str> {
    let shard_payload_size = max_packet_size
        .checked_sub(TCP_SHARD_HEADER_LEN)
        .filter(|size| *size > 0)
        .ok_or("max packet size must exceed TCP shard header")?;
    let shard_count = payload.len().div_ceil(shard_payload_size).max(1);
    let shard_count = u32::try_from(shard_count).map_err(|_| "too many shards")?;
    let mut shards = Vec::with_capacity(shard_count as usize);

    for shard_index in 0..shard_count {
        let start = shard_index as usize * shard_payload_size;
        let end = (start + shard_payload_size).min(payload.len());
        let current_payload_size =
            u32::try_from(end - start).map_err(|_| "TCP shard payload exceeds u32 length")?;
        let header = AlvrTcpShardHeader {
            common: AlvrShardHeader {
                stream_id: stream as u16,
                packet_index,
                shards_count: shard_count,
                shard_index,
            },
            shard_payload_size: current_payload_size,
        };
        let mut shard = Vec::with_capacity(TCP_SHARD_HEADER_LEN + end - start);
        shard.extend_from_slice(&header.encode()?);
        shard.extend_from_slice(&payload[start..end]);
        shards.push(shard);
    }

    Ok(shards)
}

/// Reassembles ALVR TCP shards. TCP preserves byte order, so shard indices
/// must be contiguous and in order; each length prefix must match its payload.
pub fn reassemble_tcp_shards(shards: &[Vec<u8>]) -> Result<Vec<u8>, &'static str> {
    let first = shards.first().ok_or("no shards")?;
    let first_header = AlvrTcpShardHeader::decode(first)?;
    if shards.len() != first_header.common.shards_count as usize {
        return Err("missing shard");
    }

    let mut payload = Vec::new();
    for (expected_index, shard) in shards.iter().enumerate() {
        let header = AlvrTcpShardHeader::decode(shard)?;
        if header.common.stream_id != first_header.common.stream_id
            || header.common.packet_index != first_header.common.packet_index
            || header.common.shards_count != first_header.common.shards_count
        {
            return Err("shard metadata mismatch");
        }
        if header.common.shard_index as usize != expected_index {
            return Err("TCP shards must arrive in index order");
        }
        let actual_payload_size = shard.len() - TCP_SHARD_HEADER_LEN;
        if header.shard_payload_size as usize != actual_payload_size {
            return Err("TCP shard payload length mismatch");
        }
        payload.extend_from_slice(&shard[TCP_SHARD_HEADER_LEN..]);
    }

    Ok(payload)
}

/// Splits an opaque ALVR stream payload into UDP datagrams using the pinned
/// 14-byte prefix layout. Payload serialization (including bincode headers)
/// remains the caller's responsibility.
pub fn shard_payload(
    stream: AlvrStream,
    packet_index: u32,
    payload: &[u8],
    max_datagram_size: usize,
) -> Result<Vec<Vec<u8>>, &'static str> {
    let shard_payload_size = max_datagram_size
        .checked_sub(SHARD_HEADER_LEN)
        .filter(|size| *size > 0)
        .ok_or("max datagram size must exceed shard header")?;
    let shard_count = payload.len().div_ceil(shard_payload_size).max(1);
    let shard_count = u32::try_from(shard_count).map_err(|_| "too many shards")?;
    let mut shards = Vec::with_capacity(shard_count as usize);

    for shard_index in 0..shard_count {
        let start = shard_index as usize * shard_payload_size;
        let end = (start + shard_payload_size).min(payload.len());
        let header = AlvrShardHeader {
            stream_id: stream as u16,
            packet_index,
            shards_count: shard_count,
            shard_index,
        };
        let mut shard = Vec::with_capacity(SHARD_HEADER_LEN + end.saturating_sub(start));
        shard.extend_from_slice(&header.encode()?);
        shard.extend_from_slice(&payload[start..end]);
        shards.push(shard);
    }

    Ok(shards)
}

/// Reassembles a complete ALVR UDP packet. Arrival order is irrelevant; missing,
/// duplicate, or cross-packet shards are rejected rather than guessed.
pub fn reassemble_shards(shards: &[Vec<u8>]) -> Result<Vec<u8>, &'static str> {
    let first = shards.first().ok_or("no shards")?;
    let first_header = AlvrShardHeader::decode(first)?;
    if shards.len() != first_header.shards_count as usize {
        return Err("missing shard");
    }

    let mut ordered: Vec<Option<&[u8]>> = vec![None; first_header.shards_count as usize];
    for shard in shards {
        let header = AlvrShardHeader::decode(shard)?;
        if header.stream_id != first_header.stream_id
            || header.packet_index != first_header.packet_index
            || header.shards_count != first_header.shards_count
        {
            return Err("shard metadata mismatch");
        }
        let slot = &mut ordered[header.shard_index as usize];
        if slot.is_some() {
            return Err("duplicate shard index");
        }
        *slot = Some(&shard[SHARD_HEADER_LEN..]);
    }

    let mut payload = Vec::new();
    for shard_payload in ordered {
        payload.extend_from_slice(shard_payload.ok_or("missing shard")?);
    }
    Ok(payload)
}

impl AlvrShardHeader {
    pub fn encode(self) -> Result<[u8; SHARD_HEADER_LEN], &'static str> {
        if self.shards_count == 0 || self.shard_index >= self.shards_count {
            return Err("invalid shard count/index");
        }
        let mut bytes = [0; SHARD_HEADER_LEN];
        bytes[0..2].copy_from_slice(&self.stream_id.to_le_bytes());
        bytes[2..6].copy_from_slice(&self.packet_index.to_le_bytes());
        bytes[6..10].copy_from_slice(&self.shards_count.to_le_bytes());
        bytes[10..14].copy_from_slice(&self.shard_index.to_le_bytes());
        Ok(bytes)
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, &'static str> {
        if bytes.len() < SHARD_HEADER_LEN {
            return Err("truncated shard header");
        }
        let header = Self {
            stream_id: u16::from_le_bytes(bytes[0..2].try_into().unwrap()),
            packet_index: u32::from_le_bytes(bytes[2..6].try_into().unwrap()),
            shards_count: u32::from_le_bytes(bytes[6..10].try_into().unwrap()),
            shard_index: u32::from_le_bytes(bytes[10..14].try_into().unwrap()),
        };
        if header.shards_count == 0 || header.shard_index >= header.shards_count {
            return Err("invalid shard count/index");
        }
        Ok(header)
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct AlvrPacketSequence(u32);

impl AlvrPacketSequence {
    pub fn next_index(&mut self) -> u32 {
        let current = self.0;
        self.0 = self.0.wrapping_add(1);
        current
    }
}

#[cfg(test)]
mod tests {
    use super::{
        select_transport, AlvrPacketSequence, AlvrShardHeader, AlvrStream, AlvrTransport,
        AUDIO_STREAM_ID, CONTROL_STREAM_ID, HAPTICS_STREAM_ID, SHARD_HEADER_LEN,
        STATISTICS_STREAM_ID, TRACKING_STREAM_ID, VIDEO_STREAM_ID,
    };

    #[test]
    fn stream_ids_match_the_pinned_alvr_packet_constants() {
        assert_eq!(AlvrStream::Control as u16, CONTROL_STREAM_ID);
        assert_eq!(AlvrStream::Video as u16, VIDEO_STREAM_ID);
        assert_eq!(AlvrStream::Audio as u16, AUDIO_STREAM_ID);
        assert_eq!(AlvrStream::Tracking as u16, TRACKING_STREAM_ID);
        assert_eq!(AlvrStream::Haptics as u16, HAPTICS_STREAM_ID);
        assert_eq!(AlvrStream::Statistics as u16, STATISTICS_STREAM_ID);
    }

    #[test]
    fn shard_header_matches_alvr_little_endian_layout() {
        let header = AlvrShardHeader {
            stream_id: VIDEO_STREAM_ID,
            packet_index: 0x0403_0201,
            shards_count: 2,
            shard_index: 1,
        };
        let encoded = header.encode().unwrap();
        assert_eq!(encoded.len(), SHARD_HEADER_LEN);
        assert_eq!(encoded, [1, 0, 1, 2, 3, 4, 2, 0, 0, 0, 1, 0, 0, 0]);
        assert_eq!(AlvrShardHeader::decode(&encoded), Ok(header));
    }

    #[test]
    fn rejects_truncated_or_invalid_shard_headers() {
        assert_eq!(
            AlvrShardHeader::decode(&[0; 13]),
            Err("truncated shard header")
        );
        assert_eq!(
            AlvrShardHeader {
                stream_id: 0,
                packet_index: 0,
                shards_count: 0,
                shard_index: 0
            }
            .encode(),
            Err("invalid shard count/index")
        );
        assert_eq!(
            AlvrShardHeader {
                stream_id: 0,
                packet_index: 0,
                shards_count: 1,
                shard_index: 1
            }
            .encode(),
            Err("invalid shard count/index")
        );
    }

    #[test]
    fn udp_preference_falls_back_to_tcp_when_unavailable() {
        assert_eq!(
            select_transport(AlvrTransport::Udp, false),
            AlvrTransport::Tcp
        );
        assert_eq!(
            select_transport(AlvrTransport::Udp, true),
            AlvrTransport::Udp
        );
        assert_eq!(
            select_transport(AlvrTransport::Tcp, false),
            AlvrTransport::Tcp
        );
    }

    #[test]
    fn packet_sequence_wraps_like_alvr_u32_indices() {
        let mut sequence = AlvrPacketSequence(u32::MAX);
        assert_eq!(sequence.next_index(), u32::MAX);
        assert_eq!(sequence.next_index(), 0);
    }

    #[test]
    fn fragments_and_reassembles_payload_in_any_arrival_order() {
        let payload = (0..9).collect::<Vec<u8>>();
        let shards = super::shard_payload(AlvrStream::Video, 77, &payload, 18).unwrap();
        assert_eq!(shards.len(), 3);
        assert_eq!(
            shards.iter().map(Vec::len).collect::<Vec<_>>(),
            [18, 18, 15]
        );
        let reordered = vec![shards[2].clone(), shards[0].clone(), shards[1].clone()];
        assert_eq!(super::reassemble_shards(&reordered), Ok(payload));
    }

    #[test]
    fn rejects_missing_duplicate_and_cross_packet_shards() {
        let shards = super::shard_payload(AlvrStream::Video, 77, &[1, 2, 3, 4, 5], 17).unwrap();
        assert_eq!(super::reassemble_shards(&shards[..1]), Err("missing shard"));
        assert_eq!(
            super::reassemble_shards(&[shards[0].clone(), shards[0].clone()]),
            Err("duplicate shard index")
        );
        let mut other_packet = shards[1].clone();
        other_packet[2] = other_packet[2].wrapping_add(1);
        assert_eq!(
            super::reassemble_shards(&[shards[0].clone(), other_packet]),
            Err("shard metadata mismatch")
        );
    }

    #[test]
    fn empty_payload_still_emits_one_header_only_shard() {
        let shards = super::shard_payload(AlvrStream::Control, 0, &[], 1200).unwrap();
        assert_eq!(shards.len(), 1);
        assert_eq!(shards[0].len(), SHARD_HEADER_LEN);
        assert_eq!(super::reassemble_shards(&shards), Ok(vec![]));
    }

    #[test]
    fn rejects_datagram_limit_smaller_than_header() {
        assert_eq!(
            super::shard_payload(AlvrStream::Video, 1, &[1], SHARD_HEADER_LEN),
            Err("max datagram size must exceed shard header")
        );
    }

    #[test]
    fn tcp_shards_include_the_upstream_little_endian_payload_length() {
        let payload = (0..9).collect::<Vec<u8>>();
        let shards = super::shard_tcp_payload(AlvrStream::Video, 77, &payload, 22).unwrap();

        assert_eq!(shards.len(), 3);
        assert_eq!(
            shards.iter().map(Vec::len).collect::<Vec<_>>(),
            [22, 22, 19]
        );
        assert_eq!(&shards[0][14..18], &4_u32.to_le_bytes());
        assert_eq!(&shards[1][14..18], &4_u32.to_le_bytes());
        assert_eq!(&shards[2][14..18], &1_u32.to_le_bytes());
        assert_eq!(super::reassemble_tcp_shards(&shards), Ok(payload));
    }

    #[test]
    fn tcp_reassembly_rejects_out_of_order_shards_and_bad_lengths() {
        let shards = super::shard_tcp_payload(AlvrStream::Video, 77, &[1, 2, 3, 4, 5], 21).unwrap();
        let reordered = vec![shards[1].clone(), shards[0].clone()];
        assert_eq!(
            super::reassemble_tcp_shards(&reordered),
            Err("TCP shards must arrive in index order")
        );

        let mut malformed = shards.clone();
        malformed[0][14..18].copy_from_slice(&u32::MAX.to_le_bytes());
        assert_eq!(
            super::reassemble_tcp_shards(&malformed),
            Err("TCP shard payload length mismatch")
        );
    }

    #[test]
    fn empty_tcp_payload_emits_one_header_only_shard() {
        let shards = super::shard_tcp_payload(AlvrStream::Control, 0, &[], 1200).unwrap();
        assert_eq!(shards.len(), 1);
        assert_eq!(shards[0].len(), 18);
        assert_eq!(&shards[0][14..18], &0_u32.to_le_bytes());
        assert_eq!(super::reassemble_tcp_shards(&shards), Ok(vec![]));
    }
}
