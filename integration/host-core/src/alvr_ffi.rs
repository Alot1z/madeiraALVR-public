// SPDX-License-Identifier: GPL-3.0-only

//! Narrow C ABI for the pinned ALVR host. Calls on one handle must be
//! serialized by the Swift caller; the opaque session is not internally locked.

use crate::alvr_host::{
    discover_alvr_clients, AlvrClientAdvertisement, AlvrHost, AlvrHostConfig, AlvrHostSession,
};
use alvr_packets::{DecoderInitializationConfig, Haptics, ServerControlPacket, VideoPacketHeader};
use alvr_session::CodecType;
use std::{
    ffi::{c_char, CStr},
    panic::{catch_unwind, AssertUnwindSafe},
    ptr, slice,
    time::Duration,
};

pub const MADEIRA_VR_ALVR_OK: u32 = 0;
pub const MADEIRA_VR_ALVR_NULL_POINTER: u32 = 1;
pub const MADEIRA_VR_ALVR_BUFFER_TOO_SMALL: u32 = 2;
pub const MADEIRA_VR_ALVR_INVALID_ARGUMENT: u32 = 3;
pub const MADEIRA_VR_ALVR_NO_SESSION: u32 = 4;
pub const MADEIRA_VR_ALVR_OPERATION_FAILED: u32 = 5;

#[repr(C)]
pub struct MadeiraVrAlvrHost {
    session: Option<AlvrHostSession>,
    last_error: String,
    pending_output: Option<String>,
}

fn write_pending_output(
    host: &mut MadeiraVrAlvrHost,
    value: String,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    let status = unsafe { output_string(&value, output, capacity, out_length) };
    if status == MADEIRA_VR_ALVR_BUFFER_TOO_SMALL {
        host.pending_output = Some(value);
    } else if status == MADEIRA_VR_ALVR_OK {
        host.pending_output = None;
    }
    status
}

impl MadeiraVrAlvrHost {
    fn fail(&mut self, error: impl ToString) -> u32 {
        self.last_error = error.to_string();
        MADEIRA_VR_ALVR_OPERATION_FAILED
    }

    fn succeed(&mut self) -> u32 {
        self.last_error.clear();
        MADEIRA_VR_ALVR_OK
    }
}

fn input_string(pointer: *const c_char) -> Result<String, u32> {
    if pointer.is_null() {
        return Err(MADEIRA_VR_ALVR_NULL_POINTER);
    }
    // SAFETY: the C caller guarantees a readable NUL-terminated string.
    let value = unsafe { CStr::from_ptr(pointer) };
    value
        .to_str()
        .map(str::to_owned)
        .map_err(|_| MADEIRA_VR_ALVR_INVALID_ARGUMENT)
}

unsafe fn output_string(
    value: &str,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    if out_length.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    let Ok(length) = u32::try_from(value.len()) else {
        return MADEIRA_VR_ALVR_INVALID_ARGUMENT;
    };
    // SAFETY: checked non-null; writable storage is guaranteed by the C ABI contract.
    unsafe { *out_length = length };
    if output.is_null() || capacity < length.saturating_add(1) {
        return MADEIRA_VR_ALVR_BUFFER_TOO_SMALL;
    }
    // SAFETY: capacity was checked for the bytes plus the trailing NUL.
    unsafe {
        ptr::copy_nonoverlapping(value.as_ptr(), output.cast::<u8>(), value.len());
        *output.add(value.len()) = 0;
    }
    MADEIRA_VR_ALVR_OK
}

/// Create a handle. Destroy it exactly once with `madeira_vr_alvr_host_destroy`.
#[no_mangle]
pub extern "C" fn madeira_vr_alvr_host_create() -> *mut MadeiraVrAlvrHost {
    Box::into_raw(Box::new(MadeiraVrAlvrHost {
        session: None,
        last_error: String::new(),
        pending_output: None,
    }))
}

/// # Safety
/// `host` must be null or a live handle returned by `madeira_vr_alvr_host_create`, exactly once.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_host_destroy(host: *mut MadeiraVrAlvrHost) {
    if !host.is_null() {
        // SAFETY: upheld by the caller contract above.
        drop(unsafe { Box::from_raw(host) });
    }
}

/// Discover ALVR advertisements. Use a two-call buffer pattern: first pass a
/// null output to obtain `out_length`, then allocate `out_length + 1` bytes.
/// The returned JSON is an array of `{client_id, protocol_id, hostname, addresses}`.
/// # Safety
/// `host` must be live. `out_length` must point to writable storage; `output`
/// must point to `capacity` writable bytes when capacity is nonzero.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_discover(
    host: *mut MadeiraVrAlvrHost,
    timeout_ms: u32,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    if host.is_null() || out_length.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointers are validated by the C caller contract.
    let host = unsafe { &mut *host };
    if let Some(pending) = host.pending_output.take() {
        let status = write_pending_output(host, pending, output, capacity, out_length);
        if status == MADEIRA_VR_ALVR_OK || status == MADEIRA_VR_ALVR_BUFFER_TOO_SMALL {
            host.succeed();
        }
        return status;
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        discover_alvr_clients(Duration::from_millis(timeout_ms as u64))
            .map_err(|error| error.to_string())
            .and_then(|clients| serde_json::to_string(&clients).map_err(|error| error.to_string()))
    }));
    match result {
        Ok(Ok(json)) => {
            let status = write_pending_output(host, json, output, capacity, out_length);
            if status == MADEIRA_VR_ALVR_OK || status == MADEIRA_VR_ALVR_BUFFER_TOO_SMALL {
                host.succeed();
            }
            status
        }
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic during ALVR discovery"),
    }
}

/// Connect to a client selected by the user. The call itself is the explicit
/// approval action: only this client ID is placed in the host allowlist.
/// `client_json` is one advertisement object returned by discovery.
/// # Safety
/// `host` must be live and `client_json` must be a readable NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_connect(
    host: *mut MadeiraVrAlvrHost,
    client_json: *const c_char,
) -> u32 {
    if host.is_null() || client_json.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointers are validated by the C caller contract.
    let host = unsafe { &mut *host };
    let result = catch_unwind(AssertUnwindSafe(|| {
        let json = input_string(client_json)
            .map_err(|status| format!("invalid client JSON pointer/encoding (status {status})"))?;
        let client: AlvrClientAdvertisement =
            serde_json::from_str(&json).map_err(|error| error.to_string())?;
        let mut config = AlvrHostConfig::default();
        config.approved_client_ids.insert(client.client_id.clone());
        let session = AlvrHost::new(config)
            .connect_to_client(&client)
            .map_err(|error| error.to_string())?;
        host.session = Some(session);
        Ok::<(), String>(())
    }));
    match result {
        Ok(Ok(())) => host.succeed(),
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic during ALVR connection"),
    }
}

/// Send a minimal ALVR server control packet: 0 = KeepAlive, 1 = Restarting.
/// # Safety
/// `host` must be a live handle.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_send_control(
    host: *mut MadeiraVrAlvrHost,
    packet_kind: u32,
) -> u32 {
    if host.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    let packet = match packet_kind {
        0 => ServerControlPacket::KeepAlive,
        1 => ServerControlPacket::Restarting,
        _ => return MADEIRA_VR_ALVR_INVALID_ARGUMENT,
    };
    let Some(session) = host.session.as_mut() else {
        return MADEIRA_VR_ALVR_NO_SESSION;
    };
    match catch_unwind(AssertUnwindSafe(|| session.send_control(&packet))) {
        Ok(Ok(())) => host.succeed(),
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while sending ALVR control packet"),
    }
}

/// Send ALVR DecoderConfig. codec: 0 = H.264, 1 = HEVC, 2 = AV1.
/// `configuration` contains the codec parameter-set bytes (for H.264, SPS/PPS).
/// # Safety
/// `host` must be live and `configuration` must reference `length` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_send_decoder_config(
    host: *mut MadeiraVrAlvrHost,
    codec: u32,
    configuration: *const u8,
    length: u32,
) -> u32 {
    if host.is_null() || (configuration.is_null() && length != 0) {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    let codec = match codec {
        0 => CodecType::H264,
        1 => CodecType::Hevc,
        2 => CodecType::AV1,
        _ => return MADEIRA_VR_ALVR_INVALID_ARGUMENT,
    };
    // SAFETY: pointer validity and length are guaranteed by the caller.
    let host = unsafe { &mut *host };
    let bytes = if length == 0 {
        &[][..]
    } else {
        unsafe { slice::from_raw_parts(configuration, length as usize) }
    };
    let packet = ServerControlPacket::DecoderConfig(DecoderInitializationConfig {
        codec,
        config_buffer: bytes.to_vec(),
        ext_str: "{}".into(),
    });
    let Some(session) = host.session.as_mut() else {
        return MADEIRA_VR_ALVR_NO_SESSION;
    };
    match catch_unwind(AssertUnwindSafe(|| session.send_control(&packet))) {
        Ok(Ok(())) => host.succeed(),
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while sending ALVR decoder config"),
    }
}

/// Send one ALVR haptics header. `haptics_json` is the pinned `Haptics` JSON object.
/// # Safety
/// `host` must be live and `haptics_json` must be a readable NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_send_haptics(
    host: *mut MadeiraVrAlvrHost,
    haptics_json: *const c_char,
) -> u32 {
    if host.is_null() || haptics_json.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    let result = catch_unwind(AssertUnwindSafe(|| {
        let json = input_string(haptics_json)
            .map_err(|status| format!("invalid haptics JSON pointer/encoding (status {status})"))?;
        let packet: Haptics = serde_json::from_str(&json).map_err(|error| error.to_string())?;
        let session = host
            .session
            .as_mut()
            .ok_or_else(|| "no active ALVR session".to_owned())?;
        session
            .send_haptics(&packet)
            .map_err(|error| error.to_string())
    }));
    match result {
        Ok(Ok(())) => host.succeed(),
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while sending ALVR haptics packet"),
    }
}

/// Send one ALVR video packet. `header_json` must encode the pinned
/// `VideoPacketHeader`; payload bytes are the encoded access unit.
/// # Safety
/// `host`, `header_json`, and the payload range must be valid as documented.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_send_video(
    host: *mut MadeiraVrAlvrHost,
    header_json: *const c_char,
    payload: *const u8,
    payload_length: u32,
) -> u32 {
    if host.is_null() || header_json.is_null() || (payload.is_null() && payload_length != 0) {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointers are validated by the C caller contract.
    let host = unsafe { &mut *host };
    let result = catch_unwind(AssertUnwindSafe(|| {
        let json =
            input_string(header_json).map_err(|_| "invalid video header pointer".to_owned())?;
        let header: VideoPacketHeader =
            serde_json::from_str(&json).map_err(|error| error.to_string())?;
        let bytes = if payload_length == 0 {
            &[][..]
        } else {
            unsafe { slice::from_raw_parts(payload, payload_length as usize) }
        };
        let session = host
            .session
            .as_mut()
            .ok_or_else(|| "no active ALVR session".to_owned())?;
        session
            .send_video(&header, bytes)
            .map_err(|error| error.to_string())
    }));
    match result {
        Ok(Ok(())) => host.succeed(),
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while sending ALVR video packet"),
    }
}

/// Receive one ALVR client control packet as JSON.
/// # Safety
/// `host` must be live; `out_length` and output storage follow the two-call pattern.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_receive_control(
    host: *mut MadeiraVrAlvrHost,
    timeout_ms: u32,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    if host.is_null() || out_length.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    if let Some(pending) = host.pending_output.take() {
        return write_pending_output(host, pending, output, capacity, out_length);
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        let session = host
            .session
            .as_mut()
            .ok_or_else(|| "no active ALVR session".to_owned())?;
        let packet = session
            .receive_control(Duration::from_millis(timeout_ms as u64))
            .map_err(|error| error.to_string())?;
        serde_json::to_string(&packet).map_err(|error| error.to_string())
    }));
    match result {
        Ok(Ok(json)) => {
            let status = write_pending_output(host, json, output, capacity, out_length);
            if status == MADEIRA_VR_ALVR_OK || status == MADEIRA_VR_ALVR_BUFFER_TOO_SMALL {
                host.succeed();
            }
            status
        }
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while receiving ALVR control packet"),
    }
}

/// Receive one ALVR tracking packet as JSON.
/// # Safety
/// `host` must be live; `out_length` and output storage follow the two-call pattern.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_receive_tracking(
    host: *mut MadeiraVrAlvrHost,
    timeout_ms: u32,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    if host.is_null() || out_length.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    if let Some(pending) = host.pending_output.take() {
        return write_pending_output(host, pending, output, capacity, out_length);
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        let session = host
            .session
            .as_mut()
            .ok_or_else(|| "no active ALVR session".to_owned())?;
        let packet = session
            .receive_tracking(Duration::from_millis(timeout_ms as u64))
            .map_err(|error| error.to_string())?;
        serde_json::to_string(&packet).map_err(|error| error.to_string())
    }));
    match result {
        Ok(Ok(json)) => {
            let status = write_pending_output(host, json, output, capacity, out_length);
            if status == MADEIRA_VR_ALVR_OK || status == MADEIRA_VR_ALVR_BUFFER_TOO_SMALL {
                host.succeed();
            }
            status
        }
        Ok(Err(error)) => host.fail(error),
        Err(_) => host.fail("panic while receiving ALVR tracking packet"),
    }
}

/// Copy the most recent error text using the same two-call output buffer pattern.
/// # Safety
/// `host` must be live; `out_length` and output storage follow the two-call pattern.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_last_error(
    host: *mut MadeiraVrAlvrHost,
    output: *mut c_char,
    capacity: u32,
    out_length: *mut u32,
) -> u32 {
    if host.is_null() || out_length.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    unsafe { output_string(&host.last_error, output, capacity, out_length) }
}

/// Disconnect and release the active ALVR transport session.
/// # Safety
/// `host` must be a live handle.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_alvr_disconnect(host: *mut MadeiraVrAlvrHost) -> u32 {
    if host.is_null() {
        return MADEIRA_VR_ALVR_NULL_POINTER;
    }
    // SAFETY: pointer validity is part of the caller contract.
    let host = unsafe { &mut *host };
    host.session = None;
    host.succeed()
}

#[cfg(test)]
mod tests {
    use super::*;
    use alvr_common::protocol_id;
    use mdns_sd::{ServiceDaemon, ServiceInfo};
    use std::net::{IpAddr, Ipv4Addr};

    #[test]
    fn ffi_output_buffer_reports_required_size_and_writes_terminated_json() {
        let value = "[{}]";
        let mut required = 0;
        let status = unsafe { output_string(value, ptr::null_mut(), 0, &mut required) };
        assert_eq!(status, MADEIRA_VR_ALVR_BUFFER_TOO_SMALL);
        assert_eq!(required, value.len() as u32);

        let mut output = vec![0_i8; required as usize + 1];
        let status = unsafe {
            output_string(
                value,
                output.as_mut_ptr(),
                output.len() as u32,
                &mut required,
            )
        };
        assert_eq!(status, MADEIRA_VR_ALVR_OK);
        let copied = unsafe { CStr::from_ptr(output.as_ptr()) }.to_str().unwrap();
        assert_eq!(copied, value);
    }

    #[test]
    fn ffi_pending_response_is_consumed_once_across_the_two_call_buffer_pattern() {
        let mut host = MadeiraVrAlvrHost {
            session: None,
            last_error: String::new(),
            pending_output: None,
        };
        let mut required = 0;
        let first = write_pending_output(
            &mut host,
            "one-packet".into(),
            ptr::null_mut(),
            0,
            &mut required,
        );
        assert_eq!(first, MADEIRA_VR_ALVR_BUFFER_TOO_SMALL);
        assert_eq!(host.pending_output.as_deref(), Some("one-packet"));

        let mut output = vec![0_i8; required as usize + 1];
        let pending = host.pending_output.take().unwrap();
        let second = write_pending_output(
            &mut host,
            pending,
            output.as_mut_ptr(),
            output.len() as u32,
            &mut required,
        );
        assert_eq!(second, MADEIRA_VR_ALVR_OK);
        assert_eq!(host.pending_output, None);
        assert_eq!(
            unsafe { CStr::from_ptr(output.as_ptr()) }.to_str().unwrap(),
            "one-packet"
        );
    }

    #[test]
    fn ffi_discovery_buffers_one_live_mdns_result_without_browsing_twice() {
        let daemon = ServiceDaemon::new().unwrap();
        let instance = format!("alvr-madeira-ffi-{}", std::process::id());
        let protocol = protocol_id();
        let service = ServiceInfo::new(
            alvr_sockets::MDNS_SERVICE_TYPE,
            &instance,
            "quest-ffi.local.",
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            5353,
            &[
                (alvr_sockets::MDNS_PROTOCOL_KEY, protocol.as_str()),
                (alvr_sockets::MDNS_DEVICE_ID_KEY, "quest-ffi-test"),
            ][..],
        )
        .unwrap();
        daemon.register(service).unwrap();

        let host = madeira_vr_alvr_host_create();
        let mut required = 0;
        let first =
            unsafe { madeira_vr_alvr_discover(host, 3_000, ptr::null_mut(), 0, &mut required) };
        assert_eq!(first, MADEIRA_VR_ALVR_BUFFER_TOO_SMALL);
        let mut output = vec![0_i8; required as usize + 1];
        let second = unsafe {
            madeira_vr_alvr_discover(
                host,
                3_000,
                output.as_mut_ptr(),
                output.len() as u32,
                &mut required,
            )
        };
        assert_eq!(second, MADEIRA_VR_ALVR_OK);
        let json = unsafe { CStr::from_ptr(output.as_ptr()) }.to_str().unwrap();
        let clients: Vec<AlvrClientAdvertisement> = serde_json::from_str(json).unwrap();
        assert!(clients
            .iter()
            .any(|client| client.client_id == "quest-ffi-test"));

        unsafe { madeira_vr_alvr_host_destroy(host) };
        daemon
            .unregister(&format!("{instance}.{}", alvr_sockets::MDNS_SERVICE_TYPE))
            .unwrap();
        let _ = daemon.shutdown();
    }

    #[test]
    fn ffi_host_handle_lifecycle_and_no_session_errors_are_stable() {
        let host = madeira_vr_alvr_host_create();
        assert!(!host.is_null());
        assert_eq!(
            unsafe { madeira_vr_alvr_send_control(host, 0) },
            MADEIRA_VR_ALVR_NO_SESSION
        );
        assert_eq!(
            unsafe { madeira_vr_alvr_disconnect(host) },
            MADEIRA_VR_ALVR_OK
        );
        unsafe { madeira_vr_alvr_host_destroy(host) };
    }
}
