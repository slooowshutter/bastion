//! Card E1301. The reading of a Postgres address (CONTRACTS-13.md 3.4, not
//! the TLS), what of it leaves the engine (2.7), and the ID of a database.
//!
//! The engine reads the URL itself: the parser of `tokio-postgres` refuses
//! the parameters of Prisma and Neon and the `sslmode` values `verify-ca`
//! and `verify-full`. E1302 connects with what this file read.
//!
//! **Secrets.** The password is a `Secret`, whose `Debug` prints its length
//! only. An `AddressError` names what is wrong, never a part of the value.

use bastion_core::Secret;
use sha2::{Digest, Sha256};

/// The port of an address that names none (3.4).
const DEFAULT_PORT: u16 = 5432;

/// Where the server is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum PgHost {
    /// A host name or an IP address, without the brackets of an IPv6 one.
    Tcp(String),
    /// A Unix socket folder: a host that starts with `/`.
    Socket(String),
}

/// A Postgres address as the finder read it (3.4): a URL, the libpq set of
/// an env file (2.3 rule 2), or a local Supabase (2.3 rule 3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct PgUrl {
    pub(crate) host: PgHost,
    pub(crate) port: u16,
    /// The user's name when the address names none.
    pub(crate) database: String,
    /// Never empty: an address with no user is skipped (3.4).
    pub(crate) user: String,
    /// `None`: no password, or an empty one.
    pub(crate) password: Option<Secret>,
    /// As written. Empty: none. E1302 refuses a value it does not know.
    pub(crate) sslmode: String,
    /// As written. Empty: none.
    pub(crate) channel_binding: String,
    /// `sslcert`, `sslkey` or `sslrootcert` was there: opening fails (3.4).
    pub(crate) has_certificate: bool,
}

/// Why an address does not read. The text names the fault, never a value.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub(crate) enum AddressError {
    #[error("the value is not a postgres URL")]
    NotPostgres,
    #[error("the address has no user")]
    NoUser,
    #[error("the address has no host")]
    NoHost,
    #[error("the port is not a number from 1 to 65535")]
    BadPort,
    #[error("the bracket of an IPv6 host is not closed")]
    OpenBracket,
    #[error("a percent escape does not give UTF-8")]
    NotUtf8,
}

/// True when `value` starts, with no regard to case, with `postgres://`,
/// `postgresql://` or `postgresql+<driver>://`, `<driver>` being
/// `[a-z0-9_]+` (2.3 rule 1).
pub(crate) fn is_postgres_url(value: &str) -> bool {
    scheme_end(value).is_some()
}

/// The byte where the text after `://` starts, for a scheme of 2.3 rule 1.
fn scheme_end(value: &str) -> Option<usize> {
    let bytes = value.as_bytes();
    let starts = |prefix: &str| {
        bytes
            .get(..prefix.len())
            .is_some_and(|head| head.eq_ignore_ascii_case(prefix.as_bytes()))
    };
    if let Some(plain) = ["postgres://", "postgresql://"].into_iter().find(|plain| starts(plain)) {
        return Some(plain.len());
    }
    if !starts("postgresql+") {
        return None;
    }
    let driver = &bytes["postgresql+".len()..];
    let length = driver.iter().take_while(|b| b.is_ascii_alphanumeric() || **b == b'_').count();
    (length > 0 && driver[length..].starts_with(b"://")).then_some("postgresql+".len() + length + 3)
}

/// Reads a URL `postgres[ql][+driver]://[user[:password]@][host][:port][/database][?params]`
/// (3.4), percent-decoded.
///
/// - The user and password part runs to the last `@` of the whole URL when
///   the text before its first `@` holds a `:` (a password), else to the
///   last `@` before the first `?` or `#`; the password is everything after
///   its first `:`. So a password written with a raw `/`, `@`, `?` or `#`
///   is read whole (3.4). Ceiling: with a password, an `@` in a query value
///   reads a wrong host, which fails to open; nothing leaks.
/// - After the user part, the host and the path end at the first `?` or
///   `#`; the parameters run from that `?` to a `#`. A fragment is dropped.
/// - A host in brackets is IPv6. Several hosts (`h1,h2`): the first, with
///   its own port. A host that starts with `/` is a Unix socket folder.
/// - Parameters read: `sslmode`, `channel_binding`, `host`, `port`, `user`,
///   `password`, `dbname`; they win over the parts before `?`. `sslcert`,
///   `sslkey` and `sslrootcert` set `has_certificate`. Others are dropped.
/// - Defaults: port 5432; database: the user's name. No user, or no host:
///   an error.
pub(crate) fn parse(value: &str) -> Result<PgUrl, AddressError> {
    let start = scheme_end(value).ok_or(AddressError::NotPostgres)?;
    let rest = &value[start..];
    let has_password = rest.find('@').is_some_and(|first| rest[..first].contains(':'));
    let user_end = if has_password {
        rest.rfind('@')
    } else {
        rest[..rest.find(['?', '#']).unwrap_or(rest.len())].rfind('@')
    };
    let (userinfo, after_user) = match user_end {
        Some(at) => (Some(&rest[..at]), &rest[at + 1..]),
        None => (None, rest),
    };
    let end = after_user.find(['?', '#']).unwrap_or(after_user.len());
    // The parameters run from a `?` to the fragment; none after a `#`.
    let query = after_user[end..]
        .strip_prefix('?')
        .map_or("", |query| query.split('#').next().unwrap_or_default());
    let (hosts, path) = match after_user[..end].find('/') {
        Some(slash) => after_user[..end].split_at(slash),
        None => (&after_user[..end], ""),
    };
    let mut parts = Parts::default();
    if let Some(userinfo) = userinfo {
        let (user, password) = match userinfo.split_once(':') {
            Some((user, password)) => (user, Some(password)),
            None => (userinfo, None),
        };
        parts.user = decode(user)?;
        if let Some(password) = password {
            parts.password = decode(password)?;
        }
    }
    let first = hosts.split(',').next().unwrap_or_default();
    let (host, port) = split_host(first)?;
    parts.host = decode(host)?;
    if !port.is_empty() {
        parts.port = Some(read_port(&decode(port)?)?);
    }
    parts.database = decode(path.strip_prefix('/').unwrap_or(path))?;
    for pair in query.split('&').filter(|pair| !pair.is_empty()) {
        let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
        let value = decode(value)?;
        match decode(key)?.as_str() {
            "sslmode" => parts.sslmode = value,
            "channel_binding" => parts.channel_binding = value,
            "host" => parts.host = value.split(',').next().unwrap_or_default().to_string(),
            "port" => parts.port = Some(read_port(value.split(',').next().unwrap_or_default())?),
            "user" => parts.user = value,
            "password" => parts.password = value,
            "dbname" => parts.database = value,
            "sslcert" | "sslkey" | "sslrootcert" => parts.has_certificate = true,
            _ => {}
        }
    }
    parts.finish()
}

/// The libpq set of an env file (2.3 rule 2): `PGHOST`, `PGPORT`, `PGUSER`,
/// `PGPASSWORD`, `PGDATABASE` and `PGSSLMODE`, each empty when the file has
/// none, with the defaults of 3.4. Several hosts in `PGHOST`: the first.
pub(crate) fn from_libpq(host: &str, port: &str, user: &str, password: &str, database: &str, sslmode: &str) -> Result<PgUrl, AddressError> {
    let first_port = port.split(',').next().unwrap_or_default();
    Parts {
        host: host.split(',').next().unwrap_or_default().to_string(),
        port: if first_port.is_empty() {
            None
        } else {
            Some(read_port(first_port)?)
        },
        user: user.to_string(),
        password: password.to_string(),
        database: database.to_string(),
        sslmode: sslmode.to_string(),
        ..Parts::default()
    }
    .finish()
}

/// The parts of an address while it is read.
#[derive(Default)]
struct Parts {
    host: String,
    port: Option<u16>,
    user: String,
    password: String,
    database: String,
    sslmode: String,
    channel_binding: String,
    has_certificate: bool,
}

impl Parts {
    fn finish(self) -> Result<PgUrl, AddressError> {
        if self.user.is_empty() {
            return Err(AddressError::NoUser);
        }
        let host = match self.host {
            host if host.is_empty() => return Err(AddressError::NoHost),
            host if host.starts_with('/') => PgHost::Socket(host),
            host => PgHost::Tcp(host),
        };
        Ok(PgUrl {
            host,
            port: self.port.unwrap_or(DEFAULT_PORT),
            database: if self.database.is_empty() {
                self.user.clone()
            } else {
                self.database
            },
            user: self.user,
            password: (!self.password.is_empty()).then(|| Secret::new(self.password)),
            sslmode: self.sslmode,
            channel_binding: self.channel_binding,
            has_certificate: self.has_certificate,
        })
    }
}

/// `host[:port]` or `[ipv6][:port]`, both still escaped.
fn split_host(text: &str) -> Result<(&str, &str), AddressError> {
    if let Some(inside) = text.strip_prefix('[') {
        let close = inside.find(']').ok_or(AddressError::OpenBracket)?;
        let after = &inside[close + 1..];
        return Ok((&inside[..close], after.strip_prefix(':').unwrap_or(after)));
    }
    Ok(text.split_once(':').unwrap_or((text, "")))
}

pub(super) fn read_port(text: &str) -> Result<u16, AddressError> {
    match text.parse::<u16>() {
        Ok(port) if port > 0 && text.bytes().all(|b| b.is_ascii_digit()) => Ok(port),
        _ => Err(AddressError::BadPort),
    }
}

/// Percent-decodes `text`. A `%` that is not followed by two hex digits
/// stays as it is.
pub(super) fn decode(text: &str) -> Result<String, AddressError> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        let hex = |at: usize| bytes.get(at).and_then(|b| (*b as char).to_digit(16));
        match (bytes[index], hex(index + 1), hex(index + 2)) {
            (b'%', Some(high), Some(low)) => {
                out.push((high * 16 + low) as u8);
                index += 3;
            }
            (byte, _, _) => {
                out.push(byte);
                index += 1;
            }
        }
    }
    String::from_utf8(out).map_err(|_| AddressError::NotUtf8)
}

impl PgUrl {
    /// The host as the merge of 2.4 and the ID of 2.7 compare it: in lower
    /// case.
    pub(crate) fn host_key(&self) -> String {
        match &self.host {
            PgHost::Tcp(name) | PgHost::Socket(name) => name.to_lowercase(),
        }
    }

    /// The address that leaves the engine (2.7):
    /// `postgres://<user>:••••@<host>:<port>/<database>`, with no query
    /// string; no `:••••` when there is no password; a Unix socket folder,
    /// and an IPv6 host, in brackets.
    pub(crate) fn shown(&self) -> String {
        let host = match &self.host {
            PgHost::Tcp(name) if name.contains(':') => format!("[{}]", escaped(name, ":")),
            PgHost::Tcp(name) => escaped(name, ""),
            PgHost::Socket(folder) => format!("[{}]", escaped(folder, "/")),
        };
        let mask = if self.password.is_some() { ":••••" } else { "" };
        // A decoded user or database that holds `@`, `/` or `:` must not
        // make the owner read another host: they go back to percent form.
        format!(
            "postgres://{}{mask}@{host}:{}/{}",
            escaped(&self.user, ""),
            self.port,
            escaped(&self.database, "")
        )
    }

    /// `connection_id` (2.7): the first 16 hex digits of the SHA-256 of
    /// `postgres`, NUL, host, NUL, port, NUL, database, NUL, user.
    pub(crate) fn connection_id(&self) -> String {
        let port = self.port.to_string();
        id_of(&["postgres", &self.host_key(), &port, &self.database, &self.user])
    }

    /// True for `localhost`, `127.0.0.1`, `::1` and a Unix socket folder
    /// (2.6).
    pub(crate) fn is_local(&self) -> bool {
        match &self.host {
            PgHost::Socket(_) => true,
            PgHost::Tcp(_) => is_loopback(&self.host_key()),
        }
    }
}

/// Exact local names after lowercasing and removing IPv6 brackets (2.6).
pub(super) fn is_loopback(host: &str) -> bool {
    matches!(host, "localhost" | "127.0.0.1" | "::1")
}

/// `connection_id` of a SQLite file (2.7): `sqlite`, NUL, its relative path.
pub(crate) fn sqlite_id(path: &str) -> String {
    id_of(&["sqlite", path])
}

/// The first 16 hex digits of the SHA-256 of `parts` joined by NUL.
fn id_of(parts: &[&str]) -> String {
    let digest = Sha256::digest(parts.join("\0").as_bytes());
    digest.iter().take(8).map(|byte| format!("{byte:02x}")).collect()
}

/// `text` with every byte that could change how an address reads in
/// percent form: `%`, `@`, `:`, `/`, `?`, `#`, `[`, `]`, a space, a control
/// character and every byte above ASCII. A character of `keep` stays as it is.
fn escaped(text: &str, keep: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for (at, c) in text.char_indices() {
        let plain = c.is_ascii_graphic() && !"%@:/?#[]".contains(c);
        if plain || keep.contains(c) {
            out.push(c);
        } else {
            for byte in text[at..at + c.len_utf8()].bytes() {
                out.push_str(&format!("%{byte:02X}"));
            }
        }
    }
    out
}
#[cfg(test)]
mod tests {
    use super::*;

    fn read(value: &str) -> PgUrl {
        parse(value).unwrap_or_else(|error| panic!("{value}: {error}"))
    }

    #[test]
    fn e1301_unit_the_shown_address_names_the_real_host() {
        let url = read("postgres://admin%40trusted.example.com%3A5432%2Fprod%3Fx%3D:pw@evil.example.net:5432/d%2Fb");
        let shown = url.shown();
        assert_eq!(
            shown,
            "postgres://admin%40trusted.example.com%3A5432%2Fprod%3Fx=:••••@evil.example.net:5432/d%2Fb"
        );
        assert_eq!(shown.matches('@').count(), 1);
        let mut socket = read("postgres://app@localhost/db");
        socket.host = PgHost::Socket("/tmp/pg\nsock".to_string());
        assert_eq!(socket.shown(), "postgres://app@[/tmp/pg%0Asock]:5432/db");
    }

    fn tcp(name: &str) -> PgHost {
        PgHost::Tcp(name.to_string())
    }

    fn password(url: &PgUrl) -> Option<&str> {
        url.password.as_ref().map(Secret::expose)
    }

    #[test]
    fn e1301_unit_the_schemes_of_a_postgres_url() {
        for good in [
            "postgres://a@h",
            "postgresql://a@h",
            "POSTGRES://a@h",
            "PostgreSQL://a@h",
            "postgresql+asyncpg://a@h",
            "postgresql+psycopg2://a@h",
            "postgresql+Asyncpg_2://a@h",
        ] {
            assert!(is_postgres_url(good), "{good}");
            assert_eq!(read(good).user, "a", "{good}");
        }
        for bad in [
            "postgres:/a@h",
            "postgresql+://a@h",
            "postgresql+a-b://a@h",
            "postgres+asyncpg://a@h",
            "mysql://a@h",
            " postgres://a@h",
            "",
        ] {
            assert!(!is_postgres_url(bad), "{bad}");
            assert_eq!(parse(bad), Err(AddressError::NotPostgres), "{bad}");
        }
    }

    #[test]
    fn e1301_unit_every_part_of_a_url_and_the_defaults() {
        let url = read("postgres://app:s3cret@db.example.com:6543/shop?sslmode=require");
        assert_eq!(url.host, tcp("db.example.com"));
        assert_eq!((url.port, url.database.as_str(), url.user.as_str()), (6543, "shop", "app"));
        assert_eq!(password(&url), Some("s3cret"));
        assert_eq!(url.sslmode, "require");
        assert_eq!(url.channel_binding, "");
        assert!(!url.has_certificate);
        // Port 5432; the database is the user's name.
        let bare = read("postgresql://app@db.example.com");
        assert_eq!((bare.port, bare.database.as_str()), (5432, "app"));
        assert_eq!(bare.password, None);
        let slash = read("postgresql://app@db.example.com/");
        assert_eq!(slash.database, "app");
        // An empty password is none.
        assert_eq!(read("postgres://app:@h/d").password, None);
    }

    #[test]
    fn e1301_unit_escapes_and_signs_in_a_password() {
        let url = read("postgres://us%40er:p%40ss%2Fw%3Ard@h/d%20b");
        assert_eq!((url.user.as_str(), password(&url)), ("us@er", Some("p@ss/w:rd")));
        assert_eq!(url.database, "d b");
        // Not escaped: with a password, the last `@` ends the user part.
        let raw = read("postgres://app:p@ss/w0rd@h:5433/db");
        assert_eq!((raw.user.as_str(), password(&raw)), ("app", Some("p@ss/w0rd")));
        assert_eq!((raw.host.clone(), raw.port, raw.database.as_str()), (tcp("h"), 5433, "db"));
        // The rule of 3.4 (lead, 23 Nov): a raw `/`, `@`, `?` or `#`, and
        // `%40`.
        for (value, secret, port) in [
            ("postgres://u:pa/ss@h:5432/db", "pa/ss", 5432),
            ("postgres://u:p@ss@h/db", "p@ss", 5432),
            ("postgres://u:p%40ss@h/db", "p@ss", 5432),
            ("postgres://u:a:b@c/d@h:6000/db?sslmode=require#x", "a:b@c/d", 6000),
            ("postgres://u:p@ss?x@h/db", "p@ss?x", 5432),
            ("postgres://u:p#w@h/db", "p#w", 5432),
            ("postgres://u:?#/@h:5432/db#frag", "?#/", 5432),
        ] {
            let url = read(value);
            assert_eq!((url.host.clone(), url.port), (tcp("h"), port), "{value}");
            assert_eq!((url.database.as_str(), url.user.as_str()), ("db", "u"), "{value}");
            assert_eq!(password(&url), Some(secret), "{value}");
            assert_eq!(url.shown(), format!("postgres://u:••••@h:{port}/db"), "{value}");
        }
        // A `%` with no two hex digits stays.
        assert_eq!(password(&read("postgres://a:100%@h/d")), Some("100%"));
        assert_eq!(parse("postgres://a:%ff@h/d"), Err(AddressError::NotUtf8));
    }

    #[test]
    fn e1301_unit_a_fragment_ends_the_address_and_its_parameters() {
        let url = read("postgres://u:pw@h:5433/db#sslmode=disable?user=x");
        assert_eq!((url.port, url.database.as_str(), url.user.as_str()), (5433, "db", "u"));
        assert_eq!(url.sslmode, "");
        let query = read("postgres://u@h/db?sslmode=require#&user=x");
        assert_eq!((query.sslmode.as_str(), query.user.as_str()), ("require", "u"));
        assert_eq!(read("postgres://u@h#x").database, "u");
        // With no password, an `@` after the first `?` or `#` is not the
        // end of the user part.
        let at = read("postgres://u@h/db?application_name=a@b");
        assert_eq!((at.host.clone(), at.user.as_str()), (tcp("h"), "u"));
        // The ceiling of 3.4: with a password, it is; the host is wrong, and
        // nothing of the password shows.
        let ceiling = read("postgres://u:made-up@h/db?application_name=a@b");
        assert_eq!((ceiling.host.clone(), ceiling.user.as_str()), (tcp("b"), "u"));
        assert_eq!(password(&ceiling), Some("made-up@h/db?application_name=a"));
        assert!(!ceiling.shown().contains("made-up"), "{}", ceiling.shown());
    }

    #[test]
    fn e1301_unit_hosts_ipv6_several_and_sockets() {
        let six = read("postgres://a@[::1]:5433/d");
        assert_eq!((six.host.clone(), six.port), (tcp("::1"), 5433));
        assert!(six.is_local());
        assert_eq!(read("postgres://a@[2001:db8::2]/d").host, tcp("2001:db8::2"));
        assert_eq!(parse("postgres://a@[::1/d"), Err(AddressError::OpenBracket));
        let several = read("postgres://a@one:5433,two:5434/d");
        assert_eq!((several.host.clone(), several.port), (tcp("one"), 5433));
        assert_eq!(read("postgres://a@one,two:5434/d").port, 5432);
        // The `host` parameter: a socket folder when it starts with `/`.
        let socket = read("postgresql://a@/d?host=/var/run/postgresql");
        assert_eq!(socket.host, PgHost::Socket("/var/run/postgresql".into()));
        assert!(socket.is_local());
        let escaped = read("postgresql://a@%2Ftmp%2Fpg/d");
        assert_eq!(escaped.host, PgHost::Socket("/tmp/pg".into()));
        assert_eq!(read("postgresql://a@x/d?host=other").host, tcp("other"));
        assert_eq!(parse("postgresql://a@/d"), Err(AddressError::NoHost));
    }

    #[test]
    fn e1301_unit_the_parameters_read_and_those_dropped() {
        let url = read(
            "postgres://a:pw@h/d?schema=public&pgbouncer=true&options=endpoint%3Dx&sslmode=verify-full&channel_binding=require&connect_timeout=15",
        );
        assert_eq!((url.sslmode.as_str(), url.channel_binding.as_str()), ("verify-full", "require"));
        assert!(!url.has_certificate);
        let over = read("postgres://a:pw@h:1/d?port=7&user=b&password=q%26r&dbname=e");
        assert_eq!((over.port, over.user.as_str(), over.database.as_str()), (7, "b", "e"));
        assert_eq!(password(&over), Some("q&r"));
        for certificate in ["sslcert=/c.pem", "sslkey=k", "sslrootcert=system"] {
            assert!(read(&format!("postgres://a@h/d?{certificate}")).has_certificate, "{certificate}");
        }
        // No user in the URL, one in the parameters.
        assert_eq!(read("postgres://h/d?user=b").user, "b");
    }

    #[test]
    fn e1301_unit_what_does_not_read_and_the_error_holds_no_value() {
        for (value, error) in [
            ("postgres://h/d", AddressError::NoUser),
            ("postgres://:pw@h/d", AddressError::NoUser),
            ("postgres://a@h:port/d", AddressError::BadPort),
            ("postgres://a@h:0/d", AddressError::BadPort),
            ("postgres://a@h:70000/d", AddressError::BadPort),
            ("postgres://a@h/d?port=+5", AddressError::BadPort),
        ] {
            assert_eq!(parse(value), Err(error), "{value}");
        }
        let text = AddressError::BadPort.to_string();
        assert!(!text.contains("port/d") && !text.contains("70000"), "{text}");
    }

    #[test]
    fn e1301_unit_the_libpq_set() {
        let url = from_libpq("db.local,other", "5433", "app", "pw", "", "disable").expect("reads");
        assert_eq!((url.host.clone(), url.port), (tcp("db.local"), 5433));
        assert_eq!(
            (url.database.as_str(), password(&url), url.sslmode.as_str()),
            ("app", Some("pw"), "disable")
        );
        let socket = from_libpq("/tmp", "", "app", "", "shop", "").expect("reads");
        assert_eq!(
            (socket.host.clone(), socket.port, socket.password.clone()),
            (PgHost::Socket("/tmp".into()), 5432, None)
        );
        assert_eq!(from_libpq("h", "", "", "pw", "d", ""), Err(AddressError::NoUser));
        assert_eq!(from_libpq("h", "x", "a", "", "d", ""), Err(AddressError::BadPort));
    }

    #[test]
    fn e1301_unit_the_address_that_leaves_and_the_id() {
        let url = read("postgresql://app:s3cret@Db.Example.com:6543/shop?sslmode=require");
        assert_eq!(url.shown(), "postgres://app:••••@Db.Example.com:6543/shop");
        assert_eq!(read("postgres://app@h/d").shown(), "postgres://app@h:5432/d");
        assert_eq!(
            read("postgres://a@/d?host=/var/run/postgresql").shown(),
            "postgres://a@[/var/run/postgresql]:5432/d"
        );
        assert_eq!(read("postgres://a:b@[::1]/d").shown(), "postgres://a:••••@[::1]:5432/d");
        // The ID: the rule of 2.7, the host in lower case.
        let digest = Sha256::digest(["postgres", "db.example.com", "6543", "shop", "app"].join("\0"));
        let expected: String = digest.iter().take(8).map(|b| format!("{b:02x}")).collect();
        assert_eq!(url.connection_id(), expected);
        assert_eq!(url.connection_id().len(), 16);
        assert_eq!(read("postgres://app:other@db.example.com:6543/shop").connection_id(), expected);
        let sqlite = Sha256::digest(b"sqlite\0data/app.db");
        let expected: String = sqlite.iter().take(8).map(|b| format!("{b:02x}")).collect();
        assert_eq!(sqlite_id("data/app.db"), expected);
        // The password is in no print of the address.
        assert!(!format!("{url:?}").contains("s3cret"));
        assert!(!url.shown().contains("s3cret"));
    }
}
