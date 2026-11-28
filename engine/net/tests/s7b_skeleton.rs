//! Shared change S1, second part (card S7b, lead): what S7b writes in full
//! around the skeleton of the engine cards of part 7 (CONTRACTS-7.md 15.2):
//! a pairing or a keyed `hello` ends only its own connection, the listen
//! addresses reach the pairing book, and the clock of the book.

#[path = "support/p7.rs"]
mod p7;

use std::net::SocketAddr;
use std::sync::Arc;

use p7::{Phone, TestHost, random_bytes};
use bastion_net::pairing::PairBook;
use bastion_net::ws;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body as Command;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, command_result::Result as Outcome};

/// 15.2: a `pair_request` and a keyed `hello` end at most their own
/// connection, whatever the cards behind them do; an open token connection
/// and a new one are served after them.
#[tokio::test(flavor = "multi_thread")]
async fn s7b_pairing_and_keyed_hello_end_one_connection() {
    let host = TestHost::start().await;
    let mut mac = host.mac().await;
    let phone = Phone::new(p7::PHONE_NAME);
    for round in 0..3 {
        let mut pairing = host.raw_ws().await;
        pairing.send(FromClient::PairRequest(phone.request("K7QDM2XR9FTP"))).await;
        let mut keyed = host.raw_ws().await;
        keyed
            .send(FromClient::Hello(pb::Hello {
                protocol: 2,
                protocol_min: 2,
                build: p7::BUILD.into(),
                session_id: bastion_protocol::ids::new_id(),
                client_nonce: random_bytes(32),
                ..Default::default()
            }))
            .await;
        // Whatever comes first, each connection ends or waits on its own.
        // While a card is not built, its panic closes that one socket with
        // no message: a phone keeps its request (row 1 of 4.6), never the
        // `goodbye` of a host of protocol 1 (15.2).
        match pairing.message().await {
            None | Some(FromHost::Reject(_)) => {}
            other => panic!("round {round}: a pair_request gets a reject or a close, not {other:?}"),
        }
        match keyed.message().await {
            None | Some(FromHost::KeyChallenge(_)) => {}
            other => panic!("round {round}: a keyed hello gets a challenge or a close, not {other:?}"),
        }
        let listed = mac.command(Command::ListTerminals(pb::ListTerminals {})).await.expect("a result");
        assert!(matches!(listed.result, Some(Outcome::Terminals(_))), "round {round}: {listed:?}");
        let mut fresh = host.mac().await;
        let listed = fresh.command(Command::ListTerminals(pb::ListTerminals {})).await.expect("a result");
        assert!(matches!(listed.result, Some(Outcome::Terminals(_))), "round {round}: {listed:?}");
    }
}

/// 3.1: the addresses of a pairing are the IPs of the listeners, without
/// duplicates, in their order, at most `PAIR_ADDRESSES_MAX`.
#[test]
fn s7b_book_addresses() {
    let book = PairBook::new();
    assert!(book.addresses().is_empty(), "no listener, no address");
    let listen: Vec<SocketAddr> = vec![
        "100.64.0.1:7433".parse().expect("v4"),
        "[fd7a:115c:a1e0::1]:7433".parse().expect("v6"),
        "100.64.0.1:7434".parse().expect("the same IP, another port"),
    ];
    book.set_addresses(listen.clone());
    assert_eq!(book.listen_addresses(), listen);
    assert_eq!(
        book.addresses(),
        vec![
            "100.64.0.1".parse::<std::net::IpAddr>().expect("v4"),
            "fd7a:115c:a1e0::1".parse().expect("v6")
        ]
    );
    let ten: Vec<SocketAddr> = (1..=10).map(|i| format!("100.64.0.{i}:7433").parse().expect("v4")).collect();
    book.set_addresses(ten.clone());
    assert_eq!(book.addresses(), ten[..8].iter().map(|a| a.ip()).collect::<Vec<_>>());
    book.set_addresses(Vec::new());
    assert!(book.addresses().is_empty(), "the list is replaced");
}

/// The clock of the book comes from outside.
#[test]
fn s7b_book_clock() {
    let book = PairBook::new();
    let before = p7::now_ms();
    let now = book.now();
    assert!(now >= before && now <= p7::now_ms(), "the clock of the system by default");
    book.set_clock(Arc::new(|| 42));
    assert_eq!(book.now(), 42);
}

/// 3.1, 15.2: each loopback listener of tests gives its address to the book
/// of its host; the listener on a given port listens there.
#[tokio::test(flavor = "multi_thread")]
async fn s7b_listeners_set_addresses() {
    let host = TestHost::start().await;
    assert_eq!(host.book().listen_addresses(), vec![host.ws]);
    let free = std::net::TcpListener::bind("127.0.0.1:0").expect("a free port");
    let port = free.local_addr().expect("its address").port();
    drop(free);
    let address = ws::listen_on_loopback_port_for_tests(p7::Owner, host.host.clone(), port)
        .await
        .expect("the listener on that port");
    assert_eq!(address, SocketAddr::from(([127, 0, 0, 1], port)));
    assert_eq!(host.book().listen_addresses(), vec![address]);
    let url = format!("ws://{address}{}", ws::SOCKET_PATH);
    bastion_net::client::dial_ws(&url).await.expect("it listens");
}

/// 3.1: `ws::serve` gives the addresses of its listeners to the book of its
/// host, in their order.
#[tokio::test(flavor = "multi_thread")]
async fn s7b_serve_sets_addresses() {
    let host = TestHost::start().await;
    let first = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a listener");
    let second = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a listener");
    let addresses = vec![first.local_addr().expect("address"), second.local_addr().expect("address")];
    tokio::spawn(ws::serve(vec![first, second], Vec::new(), p7::Owner, host.host.clone()));
    let deadline = tokio::time::Instant::now() + p7::PATIENCE;
    while host.book().listen_addresses() != addresses {
        assert!(tokio::time::Instant::now() < deadline, "the addresses of serve reach the book");
        tokio::task::yield_now().await;
    }
}

/// 3.1, D42: the expiry task is claimed once for each book, so each engine
/// (and each test host) starts its own.
#[test]
fn s7b_claim_expiry_task_once() {
    let book = PairBook::new();
    assert!(book.claim_expiry_task(), "the first claim");
    assert!(!book.claim_expiry_task());
    assert!(!book.claim_expiry_task());
    assert!(PairBook::new().claim_expiry_task(), "another book claims its own");
}
