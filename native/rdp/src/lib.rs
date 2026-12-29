// Kiwy's interactive Windows client. Only an authenticated tailnet host may
// supply the address and certificate. No gateway, address redirects or disk cache.
use anyhow::{ensure, Context, Result};
use ironrdp::{
    connector,
    graphics::image_processing::PixelFormat,
    input::{Database, MouseButton, MousePosition, Operation as Op, Scancode},
    pdu::{
        gcc::{ConnectionType, KeyboardType, RdpVersion},
        rdp::{
            capability_sets::{MajorPlatformType, RailSupportLevel},
            client_info::{PerformanceFlags, TimezoneInfo},
        },
    },
    session::{image::DecodedImage, ActiveStageBuilder, ActiveStageOutput as Out},
};
use ironrdp_blocking::Framed;
use rustls::{
    client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier},
    crypto,
    pki_types::{CertificateDer, ServerName, UnixTime},
    DigitallySignedStruct, SignatureScheme,
};
use sha2::{Digest, Sha256};
use std::{
    io::ErrorKind,
    net::{Ipv4Addr, SocketAddr, TcpStream},
    sync::{
        atomic::{AtomicI32, Ordering},
        mpsc::{sync_channel, Receiver, SyncSender},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};
use x509_cert::{der::Decode, Certificate};
use zeroize::Zeroizing;

#[derive(Debug)]
struct Machine([u8; 32]);
impl ServerCertVerifier for Machine {
    fn verify_server_cert(
        &self,
        cert: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, rustls::Error> {
        let digest: [u8; 32] = Sha256::digest(cert.as_ref()).into();
        if digest != self.0 {
            return Err(rustls::Error::General("Windows identity mismatch".into()));
        }
        let cert = Certificate::from_der(cert).map_err(|_| {
            rustls::Error::InvalidCertificate(rustls::CertificateError::BadEncoding)
        })?;
        let v = cert.tbs_certificate().validity();
        if now.as_secs() < v.not_before.to_unix_duration().as_secs()
            || now.as_secs() > v.not_after.to_unix_duration().as_secs()
        {
            return Err(rustls::Error::General(
                "Windows certificate outside validity".into(),
            ));
        }
        Ok(ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        m: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        crypto::verify_tls12_signature(
            m,
            cert,
            sig,
            &crypto::ring::default_provider().signature_verification_algorithms,
        )
    }
    fn verify_tls13_signature(
        &self,
        m: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        crypto::verify_tls13_signature(
            m,
            cert,
            sig,
            &crypto::ring::default_provider().signature_verification_algorithms,
        )
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        crypto::ring::default_provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}
struct LocalAccount;
impl sspi::network_client::NetworkClient for LocalAccount {
    fn send(&self, _: &sspi::generator::NetworkRequest) -> sspi::Result<Vec<u8>> {
        Err(sspi::Error::new(
            sspi::ErrorKind::UnsupportedFunction,
            "External identity servers disabled",
        ))
    }
}
fn endpoint(ip: &str, pin: &str) -> Result<(Ipv4Addr, Machine)> {
    let addr = ip.parse::<Ipv4Addr>()?;
    let [a, b, _, _] = addr.octets();
    ensure!(a == 100 && (64..128).contains(&b) && ip != "100.100.100.100");
    ensure!(pin.len() == 64 && pin.bytes().all(|b| b.is_ascii_hexdigit()));
    let mut digest = [0u8; 32];
    for (i, o) in digest.iter_mut().enumerate() {
        *o = u8::from_str_radix(&pin[i * 2..i * 2 + 2], 16)?;
    }
    ensure!(digest != [0; 32]);
    Ok((addr, Machine(digest)))
}
#[allow(deprecated)]
fn config(name: String, pass: String) -> connector::Config {
    let (domain, username) = match name.split_once('\\') {
        Some((d, u)) => (Some(d.to_owned()), u.to_owned()),
        None => (None, name),
    };
    connector::Config {
        credentials: connector::Credentials::UsernamePassword {
            username,
            password: pass,
        },
        domain,
        enable_tls: false,
        enable_credssp: true,
        enable_standard_rdp_security: false,
        keyboard_type: KeyboardType::IBM_ENHANCED,
        keyboard_subtype: 0,
        keyboard_layout: 0,
        keyboard_functional_keys_count: 12,
        connection_type: ConnectionType::Lan,
        ime_file_name: String::new(),
        dig_product_id: String::new(),
        desktop_size: connector::DesktopSize {
            width: 1600,
            height: 900,
        },
        monitor_layout: None,
        bitmap: None,
        client_build: 0,
        client_name: "Kiwy Remote".into(),
        client_dir: String::new(),
        platform: if cfg!(target_os = "android") {
            MajorPlatformType::ANDROID
        } else {
            MajorPlatformType::MACINTOSH
        },
        enable_server_pointer: true,
        request_data: None,
        autologon: false,
        enable_audio_playback: false,
        enable_audio_capture: false,
        audio_playback_mode: None,
        compression_type: None,
        pointer_software_rendering: true,
        multitransport_flags: None,
        support_dyn_vc_gfx_protocol: false,
        rdp_version: RdpVersion::V5_PLUS,
        performance_flags: PerformanceFlags::default(),
        desktop_scale_factor: 0,
        desktop_physical_size: None,
        desktop_orientation: None,
        device_scale_factor: None,
        monitor_extended_layout: None,
        relative_mouse_input: false,
        hardware_id: None,
        license_cache: None,
        timezone_info: TimezoneInfo::default(),
        alternate_shell: String::new(),
        work_dir: String::new(),
        remote_application_mode: false,
        rail_support_level: RailSupportLevel::empty(),
    }
}
type Event = (i32, i32, i32);
#[derive(Default)]
struct Frame {
    pixels: Vec<u8>,
    size: i32,
    dirty: bool,
}
struct Link {
    id: i32,
    input: SyncSender<Event>,
    frame: Arc<Mutex<Frame>>,
    phase: Arc<AtomicI32>,
}
static ACTIVE: Mutex<Option<Link>> = Mutex::new(None);
static NEXT: AtomicI32 = AtomicI32::new(1);
fn actions((kind, a, b): Event, w: u16, h: u16) -> Vec<Op> {
    use Op::*;
    let button = if a == 2 {
        MouseButton::Right
    } else {
        MouseButton::Left
    };
    let xy = |n: i32, max: u16| ((n.clamp(0, 65535) as u32 * (max - 1) as u32) / 65535) as u16;
    match kind {
        1 => vec![MouseMove(MousePosition {
            x: xy(a, w),
            y: xy(b, h),
        })],
        2 => vec![MouseButtonPressed(button)],
        3 => vec![MouseButtonReleased(button)],
        4 | 8 => vec![Op::WheelRotations(ironrdp::input::WheelRotations {
            is_vertical: kind == 4,
            rotation_units: a.clamp(-1200, 1200) as i16,
        })],
        5 => vec![KeyPressed(Scancode::from_u16(a as u16))],
        6 => vec![KeyReleased(Scancode::from_u16(a as u16))],
        7 => char::from_u32(a as u32)
            .map(|c| vec![UnicodeKeyPressed(c), UnicodeKeyReleased(c)])
            .unwrap_or_default(),
        _ => vec![],
    }
}
fn run(
    addr: Ipv4Addr,
    cert: Machine,
    user: String,
    mut password: Zeroizing<String>,
    rx: Receiver<Event>,
    frame: Arc<Mutex<Frame>>,
    phase: &AtomicI32,
) -> Result<()> {
    let tcp = TcpStream::connect_timeout(&SocketAddr::from((addr, 3389)), Duration::from_secs(8))?;
    tcp.set_read_timeout(Some(Duration::from_secs(12)))?;
    tcp.set_write_timeout(Some(Duration::from_secs(12)))?;
    tcp.set_nodelay(true)?;
    let mut client = connector::ClientConnector::new(
        config(user, std::mem::take(&mut *password)),
        tcp.local_addr()?,
    );
    let mut plain = Framed::new(tcp);
    let upgrade = ironrdp_blocking::connect_begin(&mut plain, &mut client)?;
    ensure!(plain.peek().is_empty());
    phase
        .compare_exchange(1, 2, Ordering::SeqCst, Ordering::SeqCst)
        .map_err(|_| anyhow::anyhow!("closed"))?;
    let tls =
        rustls::ClientConfig::builder_with_provider(Arc::new(crypto::ring::default_provider()))
            .with_safe_default_protocol_versions()?
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(cert))
            .with_no_client_auth();
    let mut wire = rustls::StreamOwned::new(
        rustls::ClientConnection::new(Arc::new(tls), ServerName::IpAddress(addr.into()))?,
        plain.into_inner_no_leftover(),
    );
    while wire.conn.is_handshaking() {
        wire.conn.complete_io(&mut wire.sock)?;
    }
    let der = wire
        .conn
        .peer_certificates()
        .and_then(|chain| chain.first())
        .context("cert")?;
    let parsed = Certificate::from_der(der)?;
    let public_key = parsed
        .tbs_certificate()
        .subject_public_key_info()
        .subject_public_key
        .as_bytes()
        .context("key")?
        .to_vec();
    let state = ironrdp_blocking::mark_as_upgraded(upgrade, &mut client);
    phase
        .compare_exchange(2, 3, Ordering::SeqCst, Ordering::SeqCst)
        .map_err(|_| anyhow::anyhow!("closed"))?;
    let mut wire = Framed::new(wire);
    let c = ironrdp_blocking::connect_finalize(
        state,
        client,
        &mut wire,
        &mut LocalAccount,
        addr.to_string().into(),
        public_key,
        None,
    )?
    .into_connected()?;
    let (w, h) = (c.desktop_size.width, c.desktop_size.height);
    ensure!((1..=2560).contains(&w) && (1..=1600).contains(&h));
    let mut img = DecodedImage::new(PixelFormat::RgbA32, w, h);
    let mut stage = ActiveStageBuilder {
        static_channels: c.static_channels,
        user_channel_id: c.user_channel_id,
        io_channel_id: c.io_channel_id,
        message_channel_id: c.message_channel_id,
        share_id: c.share_id,
        compression_type: c.compression_type,
        enable_server_pointer: c.enable_server_pointer,
        pointer_software_rendering: c.pointer_software_rendering,
    }
    .build();
    wire.get_inner()
        .0
        .sock
        .set_read_timeout(Some(Duration::from_millis(16)))?;
    let mut db = Database::new();
    let mut dirty = false;
    let mut last = Instant::now();
    phase
        .compare_exchange(3, 4, Ordering::SeqCst, Ordering::SeqCst)
        .map_err(|_| anyhow::anyhow!("closed"))?;
    while phase.load(Ordering::Relaxed) == 4 {
        let mut out = Vec::new();
        for ev in rx.try_iter().take(64) {
            let ops = db.apply(actions(ev, w, h));
            out.extend(stage.process_fastpath_input(&mut img, &ops)?);
        }
        match wire.read_pdu() {
            Ok((kind, data)) => {
                out.extend(stage.process(&mut img, kind, &data, wire.last_read_at())?)
            }
            Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
            Err(e) => return Err(e.into()),
        }
        for msg in out {
            match msg {
                Out::ResponseFrame(bytes) => wire.write_all(&bytes)?,
                Out::GraphicsUpdate(_) => dirty = true,
                Out::Terminate(_) | Out::DeactivateAll => return Ok(()),
                _ => {}
            }
        }
        if dirty && last.elapsed() >= Duration::from_millis(33) {
            let mut f = frame.lock().unwrap();
            f.pixels.clear();
            f.pixels.extend_from_slice(img.data());
            f.size = (i32::from(w) << 16) | i32::from(h);
            f.dirty = true;
            dirty = false;
            last = Instant::now();
        }
    }
    Ok(())
}

fn start(ip: &str, pin: &str, name: &str, pass: &[u8]) -> i32 {
    let Ok((addr, cert)) = endpoint(ip, pin) else {
        return 0;
    };
    if name.trim().is_empty()
        || name.len() > 256
        || pass.is_empty()
        || pass.len() > 2048
        || pass.contains(&0)
    {
        return 0;
    }
    let Ok(secret) = std::str::from_utf8(pass) else {
        return 0;
    };
    let password = Zeroizing::new(secret.to_owned());
    let user = name.to_owned();
    let mut active = ACTIVE.lock().unwrap();
    if active.is_some() {
        return 0;
    }
    let id = NEXT.fetch_add(1, Ordering::SeqCst);
    let (input, rx) = sync_channel(512);
    let frame = Arc::new(Mutex::new(Frame::default()));
    let phase = Arc::new(AtomicI32::new(1));
    let link = Link {
        id,
        input,
        frame: frame.clone(),
        phase: phase.clone(),
    };
    if std::thread::Builder::new()
        .name("Kiwy desktop".into())
        .spawn(move || {
            let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                run(addr, cert, user, password, rx, frame, &phase)
            }));
            phase
                .fetch_update(Ordering::SeqCst, Ordering::SeqCst, |n| {
                    if n > 0 {
                        Some(-n)
                    } else {
                        None
                    }
                })
                .ok();
        })
        .is_err()
    {
        return 0;
    }
    *active = Some(link);
    id
}
#[no_mangle]
pub extern "C" fn kiwy_send(id: i32, k: i32, x: i32, y: i32) {
    if let Some(link) = ACTIVE
        .lock()
        .unwrap()
        .as_ref()
        .filter(|l| l.id == id && l.phase.load(Ordering::Relaxed) == 4)
    {
        if link.input.try_send((k, x, y)).is_err() && k != 1 {
            link.phase.store(-4, Ordering::SeqCst)
        }
    }
}
#[no_mangle]
pub extern "C" fn kiwy_stop(id: i32) {
    let mut active = ACTIVE.lock().unwrap();
    if active.as_ref().is_some_and(|link| link.id == id) {
        if let Some(link) = active.take() {
            link.phase.store(-4, Ordering::SeqCst);
        }
    }
}
fn frame(id: i32, out: &mut [u8]) -> i32 {
    let active = ACTIVE.lock().unwrap();
    let Some(link) = active.as_ref().filter(|l| l.id == id) else {
        return -4;
    };
    let state = link.phase.load(Ordering::SeqCst);
    if state < 0 {
        return state;
    }
    let mut f = link.frame.lock().unwrap();
    if !f.dirty {
        return 0;
    }
    if f.pixels.len() > out.len() {
        return -4;
    }
    out[..f.pixels.len()].copy_from_slice(&f.pixels);
    f.dirty = false;
    f.size
}
#[cfg(target_os = "macos")]
mod apple {
    use super::*;
    use std::ffi::{c_char, CStr};
    #[no_mangle]
    unsafe extern "C" fn kiwy_start(
        ip: *const c_char,
        pin: *const c_char,
        user: *const c_char,
        pwd: *const c_char,
    ) -> i32 {
        if [ip, pin, user, pwd].iter().any(|p| p.is_null()) {
            return 0;
        }
        let s = |p| CStr::from_ptr(p).to_str().unwrap_or_default();
        start(s(ip), s(pin), s(user), CStr::from_ptr(pwd).to_bytes())
    }
    #[no_mangle]
    unsafe extern "C" fn kiwy_frame(id: i32, out: *mut u8, len: usize) -> i32 {
        if out.is_null() {
            return -4;
        }
        frame(id, std::slice::from_raw_parts_mut(out, len))
    }
}
#[cfg(target_os = "android")]
mod android {
    use super::*;
    use jni::{
        objects::{JByteArray, JByteBuffer, JClass, JString},
        JNIEnv,
    };
    #[no_mangle]
    extern "system" fn Java_dev_kiwy_remote_NativeDesktop_start(
        mut env: JNIEnv,
        _: JClass,
        ip: JString,
        pin: JString,
        user: JString,
        bytes: JByteArray,
    ) -> i32 {
        let Ok(ip) = env.get_string(&ip).map(String::from) else {
            return 0;
        };
        let Ok(pin) = env.get_string(&pin).map(String::from) else {
            return 0;
        };
        let Ok(user) = env.get_string(&user).map(String::from) else {
            return 0;
        };
        let Ok(secret) = env.convert_byte_array(&bytes) else {
            return 0;
        };
        start(&ip, &pin, &user, &Zeroizing::new(secret))
    }
    #[no_mangle]
    extern "system" fn Java_dev_kiwy_remote_NativeDesktop_send(
        _: JNIEnv,
        _: JClass,
        id: i32,
        k: i32,
        x: i32,
        y: i32,
    ) {
        kiwy_send(id, k, x, y)
    }
    #[no_mangle]
    extern "system" fn Java_dev_kiwy_remote_NativeDesktop_stop(_: JNIEnv, _: JClass, id: i32) {
        kiwy_stop(id)
    }
    #[no_mangle]
    extern "system" fn Java_dev_kiwy_remote_NativeDesktop_frame(
        env: JNIEnv,
        _: JClass,
        id: i32,
        buf: JByteBuffer,
    ) -> i32 {
        let Ok(ptr) = env.get_direct_buffer_address(&buf) else {
            return -4;
        };
        let Ok(n) = env.get_direct_buffer_capacity(&buf) else {
            return -4;
        };
        frame(id, unsafe { std::slice::from_raw_parts_mut(ptr, n) })
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn private_only() {
        let pin = "7a".repeat(32);
        for ip in [
            "100.63.255.255",
            "100.128.0.0",
            "127.0.0.1",
            "100.100.100.100",
            "example.org",
        ] {
            assert!(endpoint(ip, &pin).is_err());
        }
        assert!(endpoint("100.64.1.9", &pin).is_ok());
        assert!(endpoint("100.64.1.9", "").is_err());
        assert!(endpoint("100.64.1.9", &"0".repeat(64)).is_err());
    }
    #[test]
    fn nla_only() {
        let c = config("user".into(), String::new());
        assert!(
            c.enable_credssp && !c.enable_tls && !c.enable_standard_rdp_security && !c.autologon
        );
    }
    #[test]
    fn independent_scroll_axes() {
        for (kind, units, expected) in [(4, -1500, -1200), (8, 80, 80), (8, 5000, 1200)] {
            let ops = actions((kind, units, 0), 1600, 900);
            let [Op::WheelRotations(wheel)] = ops.as_slice() else { panic!("missing wheel input") };
            assert_eq!(wheel.is_vertical, kind == 4);
            assert_eq!(wheel.rotation_units, expected);
        }
    }
    #[test]
    fn pointer_bounds() {
        assert!(matches!(
            actions((1, 90000, -10), 1600, 900)[0],
            Op::MouseMove(MousePosition { x: 1599, y: 0 })
        ));
        assert!(actions((7, 0xd800, 0), 1600, 900).is_empty());
    }
}
