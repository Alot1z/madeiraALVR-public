// SPDX-License-Identifier: GPL-3.0-only

//! ALVR 21.0.0-dev17 host-side integration. The packet definitions, bincode
//! framing, socket multiplexing, shard framing and UDP probe are provided by
//! the exact pinned upstream `alvr_*` crates, not locally re-created.

use alvr_common::{glam::UVec2, protocol_id, protocol_id_u64, ConnectionError};
use alvr_packets::{
    ClientConnectionResult, ClientControlPacket, ClientNegotiatedStreamingConfig, Haptics,
    NegotiatedStreamingConfigExt, ServerControlPacket, StreamConfigPacket, TrackingData,
    VideoPacketHeader, VideoStreamingCapabilities, CONTROL, TRACKING, VIDEO,
};
use alvr_session::{SessionConfig, SocketTransport};
use alvr_sockets::{
    HandshakeConnection, PeerType, SocketConnection, SocketConnectionConfig, SocketPoller,
    MDNS_DEVICE_ID_KEY, MDNS_PROTOCOL_KEY, MDNS_SERVICE_TYPE,
};
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use std::{
    collections::HashSet,
    fmt,
    net::IpAddr,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct AlvrClientAdvertisement {
    pub client_id: String,
    pub protocol_id: String,
    pub hostname: String,
    pub addresses: Vec<IpAddr>,
}

impl AlvrClientAdvertisement {
    /// Parses the TXT keys used by ALVR's pinned client announcer. The current
    /// upstream announcer sends `protocol`; `device_id` is optional and falls
    /// back to the advertised hostname, matching ALVR's WelcomeSocket.
    pub fn from_service_info(info: &ServiceInfo) -> Option<Self> {
        Self::from_parts(
            info.get_hostname(),
            info.get_addresses().iter().copied().collect(),
            info.get_property_val_str(MDNS_PROTOCOL_KEY),
            info.get_property_val_str(MDNS_DEVICE_ID_KEY),
        )
    }

    fn from_resolved_service(info: &mdns_sd::ResolvedService) -> Option<Self> {
        Self::from_parts(
            info.get_hostname(),
            info.get_addresses()
                .iter()
                .map(|address| address.to_ip_addr())
                .collect(),
            info.get_property_val_str(MDNS_PROTOCOL_KEY),
            info.get_property_val_str(MDNS_DEVICE_ID_KEY),
        )
    }

    fn from_parts(
        hostname: &str,
        mut addresses: Vec<IpAddr>,
        protocol: Option<&str>,
        device_id: Option<&str>,
    ) -> Option<Self> {
        let protocol_id = protocol?.to_owned();
        let hostname = hostname.to_owned();
        let client_id = device_id.unwrap_or(&hostname).to_owned();
        addresses.sort();
        if addresses.is_empty() {
            return None;
        }

        Some(Self {
            client_id,
            protocol_id,
            hostname,
            addresses,
        })
    }
}

/// Browse for ALVR client advertisements for at most `timeout`. Incompatible
/// protocol announcements are retained for diagnostics but cannot connect.
pub fn discover_alvr_clients(
    timeout: Duration,
) -> Result<Vec<AlvrClientAdvertisement>, AlvrHostError> {
    let daemon =
        ServiceDaemon::new().map_err(|error| AlvrHostError::Discovery(error.to_string()))?;
    let receiver = daemon
        .browse(MDNS_SERVICE_TYPE)
        .map_err(|error| AlvrHostError::Discovery(error.to_string()))?;
    let deadline = Instant::now() + timeout;
    let mut clients: Vec<AlvrClientAdvertisement> = Vec::new();

    while Instant::now() < deadline {
        let remaining = deadline.saturating_duration_since(Instant::now());
        match receiver.recv_timeout(remaining) {
            Ok(ServiceEvent::ServiceResolved(info)) => {
                if let Some(client) = AlvrClientAdvertisement::from_resolved_service(&info) {
                    if let Some(existing) = clients
                        .iter_mut()
                        .find(|entry| entry.client_id == client.client_id)
                    {
                        *existing = client;
                    } else {
                        clients.push(client);
                    }
                }
            }
            Ok(_) => {}
            Err(_) => break,
        }
    }

    let _ = daemon.stop_browse(MDNS_SERVICE_TYPE);
    let _ = daemon.shutdown();
    clients.sort_by(|left, right| left.client_id.cmp(&right.client_id));
    Ok(clients)
}

#[derive(Clone, Debug)]
pub struct AlvrHostConfig {
    /// Explicit allowlist. ALVR's wire protocol has no cryptographic pairing;
    /// an advertisement is never sufficient authorization by itself.
    pub approved_client_ids: HashSet<String>,
    pub platform_string: String,
    pub preferred_view_resolution: UVec2,
    pub preferred_refresh_rate: f32,
    pub game_audio_sample_rate: u32,
    pub enable_hdr: bool,
    pub timeout: Duration,
}

impl Default for AlvrHostConfig {
    fn default() -> Self {
        Self {
            approved_client_ids: HashSet::new(),
            platform_string: "Madeira iOS".into(),
            preferred_view_resolution: UVec2::new(1832, 1920),
            preferred_refresh_rate: 90.0,
            game_audio_sample_rate: 44_100,
            enable_hdr: false,
            timeout: Duration::from_secs(5),
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum AlvrHostError {
    UntrustedClient(String),
    IncompatibleProtocol { client: String, host: String },
    NoClientAddresses,
    ClientStandby,
    MissingStreamingCapabilities,
    InvalidStreamingCapabilities(String),
    Discovery(String),
    Transport(String),
}

impl fmt::Display for AlvrHostError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UntrustedClient(client) => {
                write!(formatter, "ALVR client {client} is not approved")
            }
            Self::IncompatibleProtocol { client, host } => write!(
                formatter,
                "ALVR protocol mismatch: client={client}, host={host}"
            ),
            Self::NoClientAddresses => {
                formatter.write_str("ALVR advertisement has no IP addresses")
            }
            Self::ClientStandby => formatter.write_str("ALVR client is in standby"),
            Self::MissingStreamingCapabilities => {
                formatter.write_str("ALVR client supplied no streaming capabilities")
            }
            Self::InvalidStreamingCapabilities(reason) => {
                write!(formatter, "invalid ALVR streaming capabilities: {reason}")
            }
            Self::Discovery(reason) => write!(formatter, "ALVR mDNS discovery failed: {reason}"),
            Self::Transport(reason) => write!(formatter, "ALVR transport failed: {reason}"),
        }
    }
}

impl std::error::Error for AlvrHostError {}

pub struct AlvrHost {
    config: AlvrHostConfig,
}

impl AlvrHost {
    pub fn new(config: AlvrHostConfig) -> Self {
        Self { config }
    }

    /// Connect from the iPhone host to the Quest client's TCP listener on
    /// ALVR port 9944, exchange the real ALVR handshake packets, negotiate a
    /// stream config and establish ALVR's TCP/UDP multiplexed socket layer.
    pub fn connect_to_client(
        &self,
        client: &AlvrClientAdvertisement,
    ) -> Result<AlvrHostSession, AlvrHostError> {
        if !self.config.approved_client_ids.contains(&client.client_id) {
            return Err(AlvrHostError::UntrustedClient(client.client_id.clone()));
        }
        if client.protocol_id != protocol_id() {
            return Err(AlvrHostError::IncompatibleProtocol {
                client: client.protocol_id.clone(),
                host: protocol_id(),
            });
        }
        if client.addresses.is_empty() {
            return Err(AlvrHostError::NoClientAddresses);
        }

        let (mut handshake, _) = HandshakeConnection::connect_to(
            self.config.timeout,
            PeerType::AnyClient(client.addresses.clone()),
        )
        .map_err(|error| AlvrHostError::Transport(error.to_string()))?;

        let connection_result: ClientConnectionResult = handshake
            .recv(self.config.timeout)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))?;
        let client_info = match connection_result {
            ClientConnectionResult::ConnectionAccepted(info) => *info,
            ClientConnectionResult::ClientStandby => return Err(AlvrHostError::ClientStandby),
        };

        if client_info.client_protocol_id != protocol_id_u64() {
            return Err(AlvrHostError::IncompatibleProtocol {
                client: format!("protocol-id:{}", client_info.client_protocol_id),
                host: format!("protocol-id:{}", protocol_id_u64()),
            });
        }
        let capabilities = client_info
            .streaming_capabilities
            .ok_or(AlvrHostError::MissingStreamingCapabilities)?;

        let session_config = SessionConfig::default();
        let negotiated = negotiate_streaming_config(&capabilities, &self.config)?;
        let stream_config = StreamConfigPacket::new(&session_config, negotiated.clone())
            .map_err(|error| AlvrHostError::Transport(error.to_string()))?;
        let settings = session_config.to_settings();
        let mut socket = SocketConnection::from_client_connection(
            handshake,
            stream_config,
            SocketConnectionConfig {
                timeout: self.config.timeout,
                buffer_config: settings.connection.server_buffer_config,
                max_packet_size: settings.connection.packet_size.max(1024) as usize,
                dscp: settings.connection.dscp,
            },
        )
        .map_err(|error| AlvrHostError::Transport(error.to_string()))?;

        let control_sender =
            socket.request_stream::<ServerControlPacket>(CONTROL, SocketTransport::Tcp);
        let control_receiver =
            socket.subscribe_to_stream::<ClientControlPacket>(CONTROL, SocketTransport::Tcp, 16);
        let tracking_receiver =
            socket.subscribe_to_stream::<TrackingData>(TRACKING, SocketTransport::Udp, 16);
        let video_sender = socket.request_stream::<VideoPacketHeader>(VIDEO, SocketTransport::Udp);
        let haptics_sender =
            socket.request_stream::<Haptics>(alvr_packets::HAPTICS, SocketTransport::Udp);
        let (tcp_poller, udp_poller) = socket.into_pollers();

        let stop = Arc::new(AtomicBool::new(false));
        let mut poller_threads = vec![spawn_poller(tcp_poller, Arc::clone(&stop))];
        if let Some(udp_poller) = udp_poller {
            poller_threads.push(spawn_poller(udp_poller, Arc::clone(&stop)));
        }

        Ok(AlvrHostSession {
            negotiated,
            control_sender,
            control_receiver,
            tracking_receiver,
            video_sender,
            haptics_sender,
            stop,
            poller_threads,
        })
    }
}

fn negotiate_streaming_config(
    capabilities: &VideoStreamingCapabilities,
    config: &AlvrHostConfig,
) -> Result<ClientNegotiatedStreamingConfig, AlvrHostError> {
    if capabilities.max_view_resolution.x == 0 || capabilities.max_view_resolution.y == 0 {
        return Err(AlvrHostError::InvalidStreamingCapabilities(
            "zero maximum resolution".into(),
        ));
    }
    let rates = capabilities
        .refresh_rates
        .iter()
        .copied()
        .filter(|rate| rate.is_finite() && *rate > 0.0)
        .collect::<Vec<_>>();
    let refresh_rate_hint = rates
        .into_iter()
        .min_by(|left, right| {
            (left - config.preferred_refresh_rate)
                .abs()
                .total_cmp(&(right - config.preferred_refresh_rate).abs())
        })
        .ok_or_else(|| {
            AlvrHostError::InvalidStreamingCapabilities("no valid refresh rates".into())
        })?;

    // Keep the requested aspect ratio while respecting the Quest's maximum
    // dimensions. ALVR's encoder expects dimensions aligned to 32 pixels.
    let requested = config.preferred_view_resolution;
    if requested.x == 0 || requested.y == 0 {
        return Err(AlvrHostError::InvalidStreamingCapabilities(
            "zero requested resolution".into(),
        ));
    }
    let scale = (capabilities.max_view_resolution.x as f64 / requested.x as f64)
        .min(capabilities.max_view_resolution.y as f64 / requested.y as f64)
        .min(1.0);
    let align_down_32 = |value: f64| ((value.floor() as u32) / 32).max(1) * 32;
    let view_resolution = UVec2::new(
        align_down_32(requested.x as f64 * scale),
        align_down_32(requested.y as f64 * scale),
    );

    Ok(ClientNegotiatedStreamingConfig {
        view_resolution,
        refresh_rate_hint,
        game_audio_sample_rate: config.game_audio_sample_rate,
        foveated_encoding: None,
        encoding_gamma: if capabilities.preferred_encoding_gamma.is_finite() {
            capabilities.preferred_encoding_gamma
        } else {
            2.2
        },
        enable_hdr: config.enable_hdr && capabilities.prefer_hdr,
        ext_str: String::new(),
    }
    .with_ext(NegotiatedStreamingConfigExt {}))
}

fn spawn_poller(mut poller: SocketPoller, stop: Arc<AtomicBool>) -> JoinHandle<()> {
    thread::spawn(move || {
        while !stop.load(Ordering::Acquire) {
            match poller.poll() {
                Ok(()) | Err(ConnectionError::TryAgain(_)) => {}
                Err(ConnectionError::Other(_)) => break,
            }
        }
    })
}

pub struct AlvrHostSession {
    negotiated: ClientNegotiatedStreamingConfig,
    control_sender: alvr_sockets::StreamSender<ServerControlPacket>,
    control_receiver: alvr_sockets::StreamReceiver<ClientControlPacket>,
    tracking_receiver: alvr_sockets::StreamReceiver<TrackingData>,
    video_sender: alvr_sockets::StreamSender<VideoPacketHeader>,
    haptics_sender: alvr_sockets::StreamSender<Haptics>,
    stop: Arc<AtomicBool>,
    poller_threads: Vec<JoinHandle<()>>,
}

impl AlvrHostSession {
    pub fn negotiated_config(&self) -> &ClientNegotiatedStreamingConfig {
        &self.negotiated
    }

    pub fn send_control(&mut self, packet: &ServerControlPacket) -> Result<(), AlvrHostError> {
        self.control_sender
            .send_header(packet)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))
    }

    pub fn receive_control(
        &mut self,
        timeout: Duration,
    ) -> Result<ClientControlPacket, AlvrHostError> {
        self.control_receiver
            .recv_header(timeout)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))
    }

    pub fn receive_tracking(&mut self, timeout: Duration) -> Result<TrackingData, AlvrHostError> {
        self.tracking_receiver
            .recv_header(timeout)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))
    }

    pub fn send_video(
        &mut self,
        header: &VideoPacketHeader,
        encoded_nal: &[u8],
    ) -> Result<(), AlvrHostError> {
        self.video_sender
            .send_header_with_payload(header, encoded_nal)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))
    }

    pub fn send_haptics(&mut self, packet: &Haptics) -> Result<(), AlvrHostError> {
        self.haptics_sender
            .send_header(packet)
            .map_err(|error| AlvrHostError::Transport(error.to_string()))
    }
}

impl Drop for AlvrHostSession {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        for thread in self.poller_threads.drain(..) {
            let _ = thread.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use alvr_common::ViewParams;
    use alvr_common::{glam::UVec2, protocol_id, protocol_id_u64};
    use alvr_packets::{
        ClientConnectionResult, ClientControlPacket, ConnectionAcceptedInfo,
        DecoderInitializationConfig, FaceData, Haptics, ServerControlPacket, StreamConfigPacket,
        TrackingData, VideoPacketHeader, VideoStreamingCapabilities, VideoStreamingCapabilitiesExt,
        CONTROL, HAPTICS, VIDEO,
    };
    use alvr_session::{SessionConfig, SocketTransport};
    use alvr_sockets::{HandshakeConnection, PeerType, ServerConnectionResult, SocketConnection};
    use mdns_sd::ServiceInfo;
    use std::{
        net::{IpAddr, Ipv4Addr, TcpListener},
        sync::{
            atomic::{AtomicBool, Ordering},
            Arc, Mutex,
        },
        thread,
        time::Duration,
    };

    static HANDSHAKE_TEST_LOCK: Mutex<()> = Mutex::new(());

    fn unwrap_con<T>(result: alvr_common::ConResult<T>) -> T {
        result.unwrap_or_else(|error| panic!("{error}"))
    }

    fn test_capabilities() -> VideoStreamingCapabilities {
        VideoStreamingCapabilities {
            default_view_resolution: UVec2::new(1832, 1920),
            max_view_resolution: UVec2::new(3664, 3840),
            refresh_rates: vec![72.0, 90.0, 120.0],
            microphone_sample_rate: 48_000,
            foveated_encoding: false,
            encoder_high_profile: true,
            encoder_10_bits: false,
            encoder_av1: false,
            prefer_10bit: false,
            preferred_encoding_gamma: 2.2,
            prefer_hdr: false,
            ext_str: String::new(),
        }
        .with_ext(VideoStreamingCapabilitiesExt {})
    }

    fn test_tracking_data() -> TrackingData {
        TrackingData {
            poll_timestamp: Duration::from_millis(42),
            device_motions: vec![],
            hand_skeletons: [None, None],
            face: FaceData::default(),
            body: None,
        }
    }

    #[test]
    fn discovery_parser_reads_the_pinned_alvr_txt_contract() {
        let protocol = protocol_id();
        let info = ServiceInfo::new(
            alvr_sockets::MDNS_SERVICE_TYPE,
            "alvr-quest-test",
            "quest.local.",
            IpAddr::V4(Ipv4Addr::new(192, 0, 2, 42)),
            5353,
            &[
                (alvr_sockets::MDNS_PROTOCOL_KEY, protocol.as_str()),
                (alvr_sockets::MDNS_DEVICE_ID_KEY, "quest-3-test"),
            ][..],
        )
        .unwrap();

        let client = AlvrClientAdvertisement::from_service_info(&info).unwrap();
        assert_eq!(client.client_id, "quest-3-test");
        assert_eq!(client.protocol_id, protocol);
        assert_eq!(
            client.addresses,
            vec![IpAddr::V4(Ipv4Addr::new(192, 0, 2, 42))]
        );
    }

    #[test]
    fn discovery_falls_back_to_hostname_when_device_id_txt_is_absent() {
        let protocol = protocol_id();
        let info = ServiceInfo::new(
            alvr_sockets::MDNS_SERVICE_TYPE,
            "alvr-quest-test",
            "quest.local.",
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            5353,
            &[(alvr_sockets::MDNS_PROTOCOL_KEY, protocol.as_str())][..],
        )
        .unwrap();

        let client = AlvrClientAdvertisement::from_service_info(&info).unwrap();
        assert_eq!(client.client_id, "quest.local.");
    }

    #[test]
    fn live_mdns_browse_discovers_a_registered_alvr_client() {
        let daemon = mdns_sd::ServiceDaemon::new().unwrap();
        let protocol = protocol_id();
        let instance = format!("alvr-madeira-test-{}", std::process::id());
        let service = ServiceInfo::new(
            alvr_sockets::MDNS_SERVICE_TYPE,
            &instance,
            "quest.local.",
            IpAddr::V4(Ipv4Addr::LOCALHOST),
            5353,
            &[
                (alvr_sockets::MDNS_PROTOCOL_KEY, protocol.as_str()),
                (alvr_sockets::MDNS_DEVICE_ID_KEY, "quest-mdns-test"),
            ][..],
        )
        .unwrap();
        daemon.register(service).unwrap();

        let clients = discover_alvr_clients(Duration::from_secs(3)).unwrap();
        assert!(clients
            .iter()
            .any(|client| client.client_id == "quest-mdns-test"));
        daemon
            .unregister(&format!("{instance}.{}", alvr_sockets::MDNS_SERVICE_TYPE))
            .unwrap();
        let _ = daemon.shutdown();
    }

    #[test]
    fn streaming_negotiation_selects_supported_rate_and_caps_aligned_resolution() {
        let config = AlvrHostConfig {
            preferred_view_resolution: UVec2::new(5000, 3000),
            preferred_refresh_rate: 100.0,
            enable_hdr: true,
            ..AlvrHostConfig::default()
        };
        let negotiated = super::negotiate_streaming_config(&test_capabilities(), &config).unwrap();

        assert_eq!(negotiated.refresh_rate_hint, 90.0);
        assert!(negotiated.view_resolution.x <= 3664);
        assert!(negotiated.view_resolution.y <= 3840);
        assert_eq!(negotiated.view_resolution.x % 32, 0);
        assert_eq!(negotiated.view_resolution.y % 32, 0);
        assert!(!negotiated.enable_hdr);
    }

    #[test]
    fn rejects_unapproved_and_protocol_mismatched_clients_before_connecting() {
        let client = AlvrClientAdvertisement {
            client_id: "quest-3-test".into(),
            protocol_id: protocol_id(),
            addresses: vec![IpAddr::V4(Ipv4Addr::LOCALHOST)],
            hostname: "quest.local.".into(),
        };
        let host = AlvrHost::new(AlvrHostConfig::default());
        assert!(matches!(
            host.connect_to_client(&client),
            Err(AlvrHostError::UntrustedClient(_))
        ));

        let mut approved = AlvrHostConfig::default();
        approved
            .approved_client_ids
            .insert(client.client_id.clone());
        let host = AlvrHost::new(approved);
        let mut incompatible = client;
        incompatible.protocol_id = "21-dev16".into();
        assert!(matches!(
            host.connect_to_client(&incompatible),
            Err(AlvrHostError::IncompatibleProtocol { .. })
        ));
    }

    #[test]
    fn video_packet_header_json_shape_matches_the_swift_c_abi_contract() {
        let header = VideoPacketHeader {
            timestamp: Duration::new(1, 234_567_890),
            global_view_params: [ViewParams::DUMMY, ViewParams::DUMMY],
            foveation_center_shifts: None,
            is_idr: true,
        };
        let value = serde_json::to_value(header).unwrap();
        assert_eq!(value["timestamp"]["secs"], 1);
        assert_eq!(value["timestamp"]["nanos"], 234_567_890_u64);
        assert_eq!(
            value["global_view_params"][0]["pose"]["orientation"],
            serde_json::json!([0.0, 0.0, 0.0, 1.0])
        );
        assert_eq!(
            value["global_view_params"][0]["pose"]["position"],
            serde_json::json!([0.0, 0.0, 0.0])
        );
        assert_eq!(value["global_view_params"][0]["fov"]["left"], -1.0);
        assert!(value["foveation_center_shifts"].is_null());
        assert_eq!(value["is_idr"], true);
    }

    #[test]
    fn loopback_performs_real_alvr_handshake_stream_start_and_bidirectional_control() {
        let _guard = HANDSHAKE_TEST_LOCK.lock().unwrap();
        let timeout = Duration::from_secs(3);
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, alvr_sockets::CLIENT_PORT)).unwrap();
        let client_thread = thread::spawn(move || {
            let (mut handshake, _) = unwrap_con(HandshakeConnection::connect_to(
                timeout,
                PeerType::Server(&listener),
            ));
            handshake
                .send(&ClientConnectionResult::ConnectionAccepted(Box::new(
                    ConnectionAcceptedInfo {
                        client_protocol_id: protocol_id_u64(),
                        platform_string: "Quest 3 test client".into(),
                        server_ip: IpAddr::V4(Ipv4Addr::LOCALHOST),
                        streaming_capabilities: Some(test_capabilities()),
                    },
                )))
                .unwrap();
            let stream_config: StreamConfigPacket = unwrap_con(handshake.recv(timeout));
            assert!(stream_config.negotiated.refresh_rate_hint > 0.0);

            let settings = SessionConfig::default().to_settings();
            let mut socket = match unwrap_con(SocketConnection::from_server_connection(
                handshake,
                alvr_sockets::SocketConnectionConfig {
                    timeout,
                    buffer_config: settings.connection.client_buffer_config,
                    max_packet_size: settings.connection.packet_size as usize,
                    dscp: settings.connection.dscp,
                },
            )) {
                ServerConnectionResult::Connected(socket) => socket,
                ServerConnectionResult::Restarting => panic!("unexpected restart"),
            };
            let mut receiver =
                socket.subscribe_to_stream::<ServerControlPacket>(CONTROL, SocketTransport::Tcp, 4);
            let mut video_receiver =
                socket.subscribe_to_stream::<VideoPacketHeader>(VIDEO, SocketTransport::Udp, 4);
            let mut haptics_receiver =
                socket.subscribe_to_stream::<Haptics>(HAPTICS, SocketTransport::Udp, 4);
            let mut sender =
                socket.request_stream::<ClientControlPacket>(CONTROL, SocketTransport::Tcp);
            let mut tracking_sender =
                socket.request_stream::<TrackingData>(TRACKING, SocketTransport::Udp);
            let (mut tcp_poller, udp_poller) = socket.into_pollers();
            assert!(
                udp_poller.is_none(),
                "loopback must use ALVR's TCP-only path"
            );
            let stop = Arc::new(AtomicBool::new(false));
            let poll_stop = Arc::clone(&stop);
            let poll_thread = thread::spawn(move || {
                while !poll_stop.load(Ordering::Acquire) {
                    match tcp_poller.poll() {
                        Ok(()) | Err(alvr_common::ConnectionError::TryAgain(_)) => {}
                        Err(alvr_common::ConnectionError::Other(_)) => break,
                    }
                }
            });

            let server_packet = unwrap_con(receiver.recv_header(timeout));
            assert!(matches!(server_packet, ServerControlPacket::KeepAlive));
            sender.send_header(&ClientControlPacket::KeepAlive).unwrap();
            tracking_sender.send_header(&test_tracking_data()).unwrap();
            let decoder_config = unwrap_con(receiver.recv_header(timeout));
            assert!(matches!(
                decoder_config,
                ServerControlPacket::DecoderConfig(config)
                    if config.config_buffer == [0, 0, 1, 100, 0, 31]
            ));
            let video_packet = unwrap_con(video_receiver.recv(timeout));
            let (video_header, payload) = video_packet.get().unwrap();
            assert_eq!(video_header.timestamp, Duration::from_millis(84));
            assert!(video_header.is_idr);
            assert_eq!(payload, &[0, 0, 1, 0x65, 0x88]);
            let haptics = unwrap_con(haptics_receiver.recv_header(timeout));
            assert_eq!(haptics.device_id, 7);
            assert_eq!(haptics.duration, Duration::from_millis(25));
            assert_eq!(haptics.amplitude, 0.75);
            stop.store(true, Ordering::Release);
            poll_thread.join().unwrap();
        });

        let config = AlvrHostConfig {
            timeout,
            approved_client_ids: std::collections::HashSet::from(["quest-3-test".into()]),
            ..AlvrHostConfig::default()
        };
        let host = AlvrHost::new(config);
        let client = AlvrClientAdvertisement {
            client_id: "quest-3-test".into(),
            protocol_id: protocol_id(),
            addresses: vec![IpAddr::V4(Ipv4Addr::LOCALHOST)],
            hostname: "quest.local.".into(),
        };
        let mut session = host.connect_to_client(&client).unwrap();
        session
            .send_control(&ServerControlPacket::KeepAlive)
            .unwrap();
        let client_packet = session.receive_control(timeout).unwrap();
        assert!(matches!(client_packet, ClientControlPacket::KeepAlive));
        let tracking = session.receive_tracking(timeout).unwrap();
        assert_eq!(tracking.poll_timestamp, Duration::from_millis(42));
        session
            .send_control(&ServerControlPacket::DecoderConfig(
                DecoderInitializationConfig {
                    codec: alvr_session::CodecType::H264,
                    config_buffer: vec![0, 0, 1, 100, 0, 31],
                    ext_str: "{}".into(),
                },
            ))
            .unwrap();
        session
            .send_video(
                &VideoPacketHeader {
                    timestamp: Duration::from_millis(84),
                    global_view_params: [ViewParams::DUMMY, ViewParams::DUMMY],
                    foveation_center_shifts: None,
                    is_idr: true,
                },
                &[0, 0, 1, 0x65, 0x88],
            )
            .unwrap();
        session
            .send_haptics(&Haptics {
                device_id: 7,
                duration: Duration::from_millis(25),
                frequency: 120.0,
                amplitude: 0.75,
            })
            .unwrap();
        drop(session);
        client_thread.join().unwrap();
    }

    #[test]
    fn non_loopback_socket_handshake_negotiates_upstream_udp_probe() {
        let _guard = HANDSHAKE_TEST_LOCK.lock().unwrap();
        let route = std::net::UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).unwrap();
        if route.connect((Ipv4Addr::new(1, 1, 1, 1), 53)).is_err() {
            eprintln!("skipping UDP probe integration: no non-loopback route");
            return;
        }
        let local_ip = route.local_addr().unwrap().ip();
        if local_ip.is_loopback() {
            eprintln!("skipping UDP probe integration: route resolved to loopback");
            return;
        }

        let timeout = Duration::from_secs(4);
        let listener = TcpListener::bind((local_ip, alvr_sockets::CLIENT_PORT)).unwrap();
        let client_thread = thread::spawn(move || {
            let (mut handshake, _) = unwrap_con(HandshakeConnection::connect_to(
                timeout,
                PeerType::Server(&listener),
            ));
            handshake
                .send(&ClientConnectionResult::ConnectionAccepted(Box::new(
                    ConnectionAcceptedInfo {
                        client_protocol_id: protocol_id_u64(),
                        platform_string: "Quest UDP test client".into(),
                        server_ip: local_ip,
                        streaming_capabilities: Some(test_capabilities()),
                    },
                )))
                .unwrap();
            let _: StreamConfigPacket = unwrap_con(handshake.recv(timeout));
            let settings = SessionConfig::default().to_settings();
            let socket = match unwrap_con(SocketConnection::from_server_connection(
                handshake,
                alvr_sockets::SocketConnectionConfig {
                    timeout,
                    buffer_config: settings.connection.client_buffer_config,
                    max_packet_size: settings.connection.packet_size as usize,
                    dscp: settings.connection.dscp,
                },
            )) {
                ServerConnectionResult::Connected(socket) => socket,
                ServerConnectionResult::Restarting => panic!("unexpected restart"),
            };
            let mut tracking_sender =
                socket.request_stream::<TrackingData>(TRACKING, SocketTransport::Udp);
            let (_, udp_poller) = socket.into_pollers();
            assert!(
                udp_poller.is_some(),
                "Quest-side ALVR socket did not accept UDP"
            );
            tracking_sender.send_header(&test_tracking_data()).unwrap();
        });

        let (mut handshake, _) = unwrap_con(HandshakeConnection::connect_to(
            timeout,
            PeerType::AnyClient(vec![local_ip]),
        ));
        let _: ClientConnectionResult = unwrap_con(handshake.recv(timeout));
        let session_config = SessionConfig::default();
        let negotiated =
            super::negotiate_streaming_config(&test_capabilities(), &AlvrHostConfig::default())
                .unwrap();
        let stream_config = StreamConfigPacket::new(&session_config, negotiated).unwrap();
        let settings = session_config.to_settings();
        let mut socket = unwrap_con(SocketConnection::from_client_connection(
            handshake,
            stream_config,
            alvr_sockets::SocketConnectionConfig {
                timeout,
                buffer_config: settings.connection.server_buffer_config,
                max_packet_size: settings.connection.packet_size as usize,
                dscp: settings.connection.dscp,
            },
        ));
        let mut tracking_receiver =
            socket.subscribe_to_stream::<TrackingData>(TRACKING, SocketTransport::Udp, 4);
        let (_, udp_poller) = socket.into_pollers();
        let mut udp_poller =
            udp_poller.expect("iPhone-side ALVR socket did not complete UDP probe");
        let stop = Arc::new(AtomicBool::new(false));
        let poll_stop = Arc::clone(&stop);
        let poll_thread = thread::spawn(move || {
            while !poll_stop.load(Ordering::Acquire) {
                match udp_poller.poll() {
                    Ok(()) | Err(alvr_common::ConnectionError::TryAgain(_)) => {}
                    Err(alvr_common::ConnectionError::Other(_)) => break,
                }
            }
        });
        let tracking = unwrap_con(tracking_receiver.recv_header(timeout));
        assert_eq!(tracking.poll_timestamp, Duration::from_millis(42));
        stop.store(true, Ordering::Release);
        poll_thread.join().unwrap();
        client_thread.join().unwrap();
    }
}
