//! Card E1302. The TLS of a Postgres session (CONTRACTS-13.md 3.4): an
//! adapter of `tokio-postgres`'s `MakeTlsConnect` on `tokio-rustls`, with
//! the engine's provider (`ring`), the table of `sslmode`, and the
//! `tls-server-end-point` channel binding of SCRAM (RFC 5929 section 4.1).
//!
//! The same `Tls` goes to a session and to its cancel requests, so a cancel
//! uses the session's TLS mode (3.8, 3.10).

use std::future::Future;
use std::io;
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};

use rustls::client::WebPkiServerVerifier;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{CertificateError, ClientConfig, DigitallySignedStruct, RootCertStore, SignatureScheme};
use sha2::{Digest, Sha224, Sha256, Sha384, Sha512};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};
use tokio_postgres::config::{ChannelBinding as Binding, SslMode};
use tokio_postgres::tls::{ChannelBinding, MakeTlsConnect, TlsConnect, TlsStream};
use tokio_rustls::TlsConnector;

/// How the server's certificate is checked (3.4).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Check {
    /// Any certificate; the handshake's signatures are still checked.
    NotChecked,
    /// `verify-ca`: the chain against the system's roots.
    Chain,
    /// `verify-full`: the chain and the host name.
    Full,
}

/// What `sslmode` and `channel_binding` of an address ask (3.4).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Modes {
    pub(crate) ssl: SslMode,
    pub(crate) check: Check,
    pub(crate) binding: Binding,
}

/// The table of 3.4. An unknown value is the text of the `TOOL_FAILED`.
pub(crate) fn modes(sslmode: &str, channel_binding: &str) -> Result<Modes, String> {
    let (ssl, check) = match sslmode {
        "disable" => (SslMode::Disable, Check::NotChecked),
        "" | "allow" | "prefer" => (SslMode::Prefer, Check::NotChecked),
        "require" => (SslMode::Require, Check::NotChecked),
        "verify-ca" => (SslMode::Require, Check::Chain),
        "verify-full" => (SslMode::Require, Check::Full),
        other => return Err(format!("Unknown sslmode {other}.")),
    };
    // libpq's default is `prefer`; it refuses a value it does not know, and
    // so does the engine, with the words of the `sslmode` row.
    let binding = match channel_binding {
        "" | "prefer" => Binding::Prefer,
        "require" => Binding::Require,
        "disable" => Binding::Disable,
        other => return Err(format!("Unknown channel_binding {other}.")),
    };
    Ok(Modes { ssl, check, binding })
}

/// A TLS handshake that failed, told apart from every other failure of a
/// connect: with `prefer`, it is tried once more without TLS (3.4).
#[derive(Debug, thiserror::Error)]
#[error(transparent)]
pub(crate) struct Handshake(#[from] io::Error);

/// True when opening a session failed in its TLS handshake.
pub(crate) fn handshake_failed(error: &tokio_postgres::Error) -> bool {
    std::error::Error::source(error).is_some_and(|cause| cause.is::<Handshake>())
}

/// The TLS of one session and of its cancel requests. `None`: no TLS
/// (`disable`, or a Unix socket).
#[derive(Clone)]
pub(crate) struct Tls(Option<Arc<ClientConfig>>);

impl Tls {
    /// The TLS for `ssl` and `check`. `verify-ca` and `verify-full` read
    /// the system's roots, off the runtime. An error is the `<reason>` of
    /// "Could not connect to <address>: <reason>." (3.1 rule 6).
    pub(crate) async fn new(ssl: SslMode, check: Check) -> Result<Tls, String> {
        if ssl == SslMode::Disable {
            return Ok(Tls(None));
        }
        let roots = match check {
            Check::NotChecked => None,
            Check::Chain | Check::Full => Some(
                tokio::task::spawn_blocking(system_roots)
                    .await
                    .map_err(|error| format!("the roots of the system could not be read: {error}"))??,
            ),
        };
        client_config(check, roots).map(|config| Tls(Some(Arc::new(config))))
    }
}

/// Non-Postgres TLS clients must always verify both the chain and the name.
pub(super) async fn verified_connector() -> Result<TlsConnector, bastion_core::EngineError> {
    let Tls(config) = Tls::new(SslMode::Require, Check::Full)
        .await
        .map_err(|error| bastion_core::EngineError::internal("Could not load trusted certificates", error))?;
    config
        .map(TlsConnector::from)
        .ok_or_else(|| bastion_core::EngineError::invalid("A verified TLS client is required."))
}

/// The roots of the system (`rustls-native-certs`). Blocking.
fn system_roots() -> Result<RootCertStore, String> {
    let native = rustls_native_certs::load_native_certs();
    for error in &native.errors {
        tracing::warn!(%error, "a root of the system is not read and is skipped");
    }
    let mut roots = RootCertStore::empty();
    let (_, skipped) = roots.add_parsable_certificates(native.certs);
    if skipped > 0 {
        tracing::warn!(skipped, "roots of the system do not parse and are skipped");
    }
    if roots.is_empty() {
        return Err("the system holds no trusted root".to_string());
    }
    Ok(roots)
}

fn client_config(check: Check, roots: Option<RootCertStore>) -> Result<ClientConfig, String> {
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let builder = ClientConfig::builder_with_provider(provider.clone())
        .with_safe_default_protocol_versions()
        .map_err(|error| error.to_string())?;
    let verifier: Arc<dyn ServerCertVerifier> = match (check, roots) {
        (Check::NotChecked, _) => Arc::new(NotChecked(provider)),
        (_, None) => return Err("the system holds no trusted root".to_string()),
        (check, Some(roots)) => {
            let webpki = WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider)
                .build()
                .map_err(|error| error.to_string())?;
            if check == Check::Full {
                webpki
            } else {
                Arc::new(ChainOnly(webpki))
            }
        }
    };
    Ok(builder.dangerous().with_custom_certificate_verifier(verifier).with_no_client_auth())
}

/// "Not checked" (3.4, decision 3): any certificate, as libpq's `require`;
/// the signatures of the handshake are still verified with the provider's
/// algorithms, so the session is bound to the key of the certificate shown.
#[derive(Debug)]
struct NotChecked(Arc<CryptoProvider>);

impl ServerCertVerifier for NotChecked {
    fn verify_server_cert(
        &self,
        _end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(message, cert, dss, &self.0.signature_verification_algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(message, cert, dss, &self.0.signature_verification_algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.0.signature_verification_algorithms.supported_schemes()
    }
}

/// `verify-ca`: the chain is checked against the roots, the host name is
/// not. The verifier of `rustls` checks the chain before the name, so a
/// name that does not match means the chain was good.
#[derive(Debug)]
struct ChainOnly(Arc<WebPkiServerVerifier>);

impl ServerCertVerifier for ChainOnly {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        match self
            .0
            .verify_server_cert(end_entity, intermediates, server_name, ocsp_response, now)
        {
            Err(rustls::Error::InvalidCertificate(CertificateError::NotValidForName | CertificateError::NotValidForNameContext { .. })) => {
                Ok(ServerCertVerified::assertion())
            }
            other => other,
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.0.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.0.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.0.supported_verify_schemes()
    }
}

impl<S> MakeTlsConnect<S> for Tls
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    type Stream = Stream<S>;
    type TlsConnect = Connect;
    type Error = io::Error;

    /// `tokio-postgres` asks this also for a Unix socket (an empty
    /// `domain`) and for `disable`, where it never connects: the name is
    /// read only when the handshake starts.
    fn make_tls_connect(&mut self, domain: &str) -> Result<Connect, io::Error> {
        Ok(Connect {
            config: self.0.clone(),
            domain: domain.to_string(),
        })
    }
}

/// One handshake to come.
pub(crate) struct Connect {
    config: Option<Arc<ClientConfig>>,
    domain: String,
}

impl<S> TlsConnect<S> for Connect
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    type Stream = Stream<S>;
    type Error = Handshake;
    type Future = Pin<Box<dyn Future<Output = Result<Stream<S>, Handshake>> + Send>>;

    fn connect(self, stream: S) -> Self::Future {
        Box::pin(async move {
            let config = self.config.ok_or_else(|| io::Error::other("TLS is off for this address"))?;
            let name = ServerName::try_from(self.domain).map_err(|error| io::Error::new(io::ErrorKind::InvalidInput, error))?;
            let stream = TlsConnector::from(config).connect(name, stream).await?;
            Ok(Stream(stream))
        })
    }
}

/// A session over TLS.
pub(crate) struct Stream<S>(tokio_rustls::client::TlsStream<S>);

impl<S: AsyncRead + AsyncWrite + Unpin> AsyncRead for Stream<S> {
    fn poll_read(self: Pin<&mut Self>, cx: &mut Context<'_>, buffer: &mut ReadBuf<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.get_mut().0).poll_read(cx, buffer)
    }
}

impl<S: AsyncRead + AsyncWrite + Unpin> AsyncWrite for Stream<S> {
    fn poll_write(self: Pin<&mut Self>, cx: &mut Context<'_>, buffer: &[u8]) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.get_mut().0).poll_write(cx, buffer)
    }

    fn poll_flush(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.get_mut().0).poll_flush(cx)
    }

    fn poll_shutdown(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.get_mut().0).poll_shutdown(cx)
    }
}

impl<S: AsyncRead + AsyncWrite + Unpin> TlsStream for Stream<S> {
    /// `tls-server-end-point` of the server's certificate; none when its
    /// signature's hash is not one RFC 5929 names, and SCRAM then goes on
    /// without binding (`prefer`) or fails (`require`).
    fn channel_binding(&self) -> ChannelBinding {
        let (_, connection) = self.0.get_ref();
        match connection
            .peer_certificates()
            .and_then(|chain| chain.first())
            .and_then(|end| end_point(end))
        {
            Some(hash) => ChannelBinding::tls_server_end_point(hash),
            None => ChannelBinding::none(),
        }
    }
}

/// The hash of a signature algorithm (RFC 5929 section 4.1).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Hash {
    Sha224,
    Sha256,
    Sha384,
    Sha512,
}

/// RFC 5929 section 4.1: the certificate hashed by the hash of its
/// signature algorithm, SHA-256 for MD5 and SHA-1.
fn end_point(certificate: &[u8]) -> Option<Vec<u8>> {
    Some(match signature_hash(certificate)? {
        Hash::Sha224 => Sha224::digest(certificate).to_vec(),
        Hash::Sha256 => Sha256::digest(certificate).to_vec(),
        Hash::Sha384 => Sha384::digest(certificate).to_vec(),
        Hash::Sha512 => Sha512::digest(certificate).to_vec(),
    })
}

/// The prefix of the OIDs `1.2.840.113549.1.1.n` (RSA with a hash).
const RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01];
/// `1.2.840.10045.4.1`, ECDSA with SHA-1.
const ECDSA_SHA1: &[u8] = &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x01];
/// The prefix of the OIDs `1.2.840.10045.4.3.n` (ECDSA with SHA-2).
const ECDSA_SHA2: &[u8] = &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03];

/// The hash of the `signatureAlgorithm` of a certificate's DER:
/// `Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm
/// SEQUENCE { algorithm OID, … }, signatureValue }`.
fn signature_hash(der: &[u8]) -> Option<Hash> {
    let (certificate, _) = element(der, 0x30)?;
    let (_, after_tbs) = element(certificate, 0x30)?;
    let (algorithm, _) = element(after_tbs, 0x30)?;
    let (oid, _) = element(algorithm, 0x06)?;
    let last = |prefix: &[u8]| match oid.strip_prefix(prefix) {
        Some(&[last]) => Some(last),
        _ => None,
    };
    if oid == ECDSA_SHA1 {
        return Some(Hash::Sha256);
    }
    match (last(RSA), last(ECDSA_SHA2)) {
        (Some(4 | 5 | 11), _) | (_, Some(2)) => Some(Hash::Sha256),
        (Some(12), _) | (_, Some(3)) => Some(Hash::Sha384),
        (Some(13), _) | (_, Some(4)) => Some(Hash::Sha512),
        (Some(14), _) | (_, Some(1)) => Some(Hash::Sha224),
        _ => None,
    }
}

/// The content of the DER element with `tag` at the start of `der`, and
/// what follows it. `None` for another tag or a length that does not fit.
fn element(der: &[u8], tag: u8) -> Option<(&[u8], &[u8])> {
    let (&first, rest) = der.split_first()?;
    if first != tag {
        return None;
    }
    let (&length, rest) = rest.split_first()?;
    let (length, rest) = if length < 0x80 {
        (usize::from(length), rest)
    } else {
        let count = usize::from(length & 0x7f);
        if count == 0 || count > 4 {
            return None;
        }
        let bytes = rest.get(..count)?;
        (
            bytes.iter().fold(0, |sum, byte| (sum << 8) | usize::from(*byte)),
            rest.get(count..)?,
        )
    };
    Some((rest.get(..length)?, rest.get(length..)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A DER element of `tag` holding `content`.
    fn der(tag: u8, content: &[u8]) -> Vec<u8> {
        let mut out = vec![tag];
        match content.len() {
            length if length < 0x80 => out.push(length as u8),
            length if length < 0x100 => out.extend([0x81, length as u8]),
            length => out.extend([0x82, (length >> 8) as u8, length as u8]),
        }
        out.extend_from_slice(content);
        out
    }

    /// A certificate's outline: a `tbsCertificate` of `tbs` bytes, then the
    /// algorithm `oid`, then a signature.
    fn certificate(tbs: usize, oid: &[u8]) -> Vec<u8> {
        let mut inside = der(0x30, &vec![0x02; tbs]);
        let mut algorithm = der(0x06, oid);
        algorithm.extend([0x05, 0x00]);
        inside.extend(der(0x30, &algorithm));
        inside.extend(der(0x03, &[0x00, 0xab, 0xcd]));
        der(0x30, &inside)
    }

    fn oid(prefix: &[u8], last: u8) -> Vec<u8> {
        let mut oid = prefix.to_vec();
        oid.push(last);
        oid
    }

    #[test]
    fn e1302_unit_the_table_of_sslmode() {
        let mode = |sslmode: &str| modes(sslmode, "").map(|m| (m.ssl, m.check));
        assert_eq!(mode("disable"), Ok((SslMode::Disable, Check::NotChecked)));
        for prefer in ["", "allow", "prefer"] {
            assert_eq!(mode(prefer), Ok((SslMode::Prefer, Check::NotChecked)), "{prefer}");
        }
        assert_eq!(mode("require"), Ok((SslMode::Require, Check::NotChecked)));
        assert_eq!(mode("verify-ca"), Ok((SslMode::Require, Check::Chain)));
        assert_eq!(mode("verify-full"), Ok((SslMode::Require, Check::Full)));
        assert_eq!(mode("Require"), Err("Unknown sslmode Require.".to_string()));
        assert_eq!(mode("bogus"), Err("Unknown sslmode bogus.".to_string()));
        let binding = |value: &str| modes("require", value).map(|m| m.binding);
        assert_eq!(binding(""), Ok(Binding::Prefer));
        assert_eq!(binding("prefer"), Ok(Binding::Prefer));
        assert_eq!(binding("require"), Ok(Binding::Require));
        assert_eq!(binding("disable"), Ok(Binding::Disable));
        assert_eq!(binding("always"), Err("Unknown channel_binding always.".to_string()));
    }

    #[test]
    fn e1302_unit_the_hash_of_each_signature_algorithm() {
        for (algorithm, hash) in [
            (oid(RSA, 4), Some(Hash::Sha256)),
            (oid(RSA, 5), Some(Hash::Sha256)),
            (oid(RSA, 11), Some(Hash::Sha256)),
            (oid(RSA, 12), Some(Hash::Sha384)),
            (oid(RSA, 13), Some(Hash::Sha512)),
            (oid(RSA, 14), Some(Hash::Sha224)),
            (ECDSA_SHA1.to_vec(), Some(Hash::Sha256)),
            (oid(ECDSA_SHA2, 1), Some(Hash::Sha224)),
            (oid(ECDSA_SHA2, 2), Some(Hash::Sha256)),
            (oid(ECDSA_SHA2, 3), Some(Hash::Sha384)),
            (oid(ECDSA_SHA2, 4), Some(Hash::Sha512)),
            // RSASSA-PSS and Ed25519: RFC 5929 names no hash for them.
            (oid(RSA, 10), None),
            (vec![0x2b, 0x65, 0x70], None),
        ] {
            // A short and a long `tbsCertificate`: one and two length bytes.
            for tbs in [10, 300] {
                assert_eq!(signature_hash(&certificate(tbs, &algorithm)), hash, "{algorithm:02x?} {tbs}");
            }
        }
    }

    #[test]
    fn e1302_unit_the_end_point_is_the_hash_of_the_whole_certificate() {
        let sha256 = certificate(40, &oid(RSA, 5));
        assert_eq!(end_point(&sha256), Some(Sha256::digest(&sha256).to_vec()));
        let sha384 = certificate(40, &oid(ECDSA_SHA2, 3));
        assert_eq!(end_point(&sha384).map(|hash| hash.len()), Some(48));
        assert_eq!(end_point(&certificate(40, &oid(RSA, 10))), None);
    }

    #[test]
    fn e1302_unit_der_that_does_not_read_gives_none() {
        let good = certificate(20, &oid(RSA, 11));
        assert!(signature_hash(&good).is_some());
        for cut in [0, 1, 2, 10, good.len() - 1] {
            // A cut certificate keeps its outer length, which no longer fits.
            assert_eq!(signature_hash(&good[..cut]), None, "{cut}");
        }
        assert_eq!(element(&[0x31, 0x00], 0x30), None);
        assert_eq!(element(&[0x30, 0x80], 0x30), None);
        assert_eq!(element(&[0x30, 0x85, 1, 1, 1, 1, 1], 0x30), None);
        assert_eq!(
            element(&[0x30, 0x81, 0x02, 0xaa, 0xbb, 0xcc], 0x30),
            Some((&[0xaa, 0xbb][..], &[0xcc][..]))
        );
    }
}
