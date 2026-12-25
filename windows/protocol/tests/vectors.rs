//! Checks this library against `protocol/vectors.json`, which the released Swift package made.

use std::sync::LazyLock;

use macremote_protocol::{
    AuthClient, AuthServer, Envelope, Ephemeral, ErrorInfo, Frame, HandshakeMessage, PairingClient,
    PairingServer, ProtocolError, Secret, SecureChannel, VERSION, limits, probe_id, sanitized_name,
};
use serde_json::Value;

static VECTORS: LazyLock<Value> = LazyLock::new(|| {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../protocol/vectors.json");
    let text = std::fs::read_to_string(path).expect("protocol/vectors.json is in the repository");
    serde_json::from_str(&text).expect("the vectors are JSON")
});

/// The cases of a group. The count makes sure that none is skipped without anyone noticing.
fn cases(group: &str, count: usize) -> &'static [Value] {
    let cases = VECTORS[group].as_array().expect("a list of cases");
    assert_eq!(cases.len(), count, "{group}");
    cases
}

fn text<'a>(case: &'a Value, key: &str) -> &'a str {
    case[key]
        .as_str()
        .unwrap_or_else(|| panic!("no text {key} in {case}"))
}

fn bytes(case: &Value, key: &str) -> Vec<u8> {
    hex::decode(text(case, key)).expect("hex")
}

fn key(case: &Value, key: &str) -> [u8; 32] {
    bytes(case, key).try_into().expect("32 bytes")
}

/// Same content: field order doesn't matter and 2000 equals 2000.0.
fn same_json(actual: &[u8], expected: &str) -> bool {
    fn same(a: &Value, b: &Value) -> bool {
        match (a, b) {
            (Value::Number(a), Value::Number(b)) => a.as_f64() == b.as_f64(),
            (Value::Array(a), Value::Array(b)) => {
                a.len() == b.len() && a.iter().zip(b).all(|(a, b)| same(a, b))
            }
            (Value::Object(a), Value::Object(b)) => {
                a.len() == b.len()
                    && a.iter()
                        .all(|(key, a)| b.get(key).is_some_and(|b| same(a, b)))
            }
            _ => a == b,
        }
    }
    let actual: Value = serde_json::from_slice(actual).expect("our JSON");
    let expected: Value = serde_json::from_str(expected).expect("expected JSON");
    same(&actual, &expected)
}

#[track_caller]
fn assert_same_json(actual: &[u8], expected: &str) {
    assert!(
        same_json(actual, expected),
        "\n   ours: {}\n theirs: {expected}",
        String::from_utf8_lossy(actual)
    );
}

/// Reading as a computer does: decode, then check the values.
fn read(json: &str) -> Result<Envelope, ProtocolError> {
    let envelope = Envelope::decode(json.as_bytes())?;
    if let Envelope::Command { command, .. } = &envelope {
        command.validate()?;
    }
    Ok(envelope)
}

#[test]
fn version_matches() {
    assert_eq!(VECTORS["protocolVersion"].as_i64(), Some(VERSION));
}

#[test]
fn messages_are_accepted_or_refused() {
    for case in cases("acceptOrRefuse", 42) {
        let json = text(case, "json");
        match read(json) {
            Ok(envelope) => {
                assert_eq!(case["accepted"], true, "accepted {json}");
                assert_same_json(&envelope.encode(), text(case, "readAs"));
            }
            Err(error) => {
                assert_eq!(case["accepted"], false, "{error} in {json}");
                let code = ErrorInfo::from(&error).code.name();
                assert_eq!(code, text(case, "errorCode"), "{json}");
                let id = probe_id(json.as_bytes());
                assert_eq!(id.as_deref(), case["answerID"].as_str(), "{json}");
            }
        }
    }
}

#[test]
fn handshake_messages_are_accepted_or_refused() {
    for case in cases("acceptOrRefuseHandshake", 6) {
        let json = text(case, "json");
        match HandshakeMessage::decode(json.as_bytes()) {
            Ok(message) => {
                assert_eq!(case["accepted"], true, "accepted {json}");
                assert_same_json(&message.encode(), text(case, "readAs"));
            }
            Err(error) => {
                assert_eq!(case["accepted"], false, "{error} in {json}");
                // The vectors hold Swift's description of the error.
                let swift = match error {
                    ProtocolError::UnsupportedVersion(version) => {
                        format!("unsupportedVersion({version})")
                    }
                    ProtocolError::Malformed(detail) => format!("malformed(\"{detail}\")"),
                    other => panic!("{other:?} for {json}"),
                };
                assert_eq!(swift, text(case, "error"));
            }
        }
    }
}

#[test]
fn commands_survive_a_round_trip_and_have_the_same_properties() {
    for case in cases("commands", 94) {
        let json = text(case, "json");
        let envelope = read(json).unwrap_or_else(|error| panic!("{error} in {json}"));
        assert_same_json(&envelope.encode(), json);
        let Envelope::Command { command, .. } = envelope else {
            panic!("not a command: {json}");
        };
        assert_eq!(case["answeredOnSuccess"], !command.is_streaming(), "{json}");
        assert_eq!(
            case["needsInputAccess"],
            command.needs_input_access(),
            "{json}"
        );
    }
}

#[test]
fn messages_from_the_computer_survive_a_round_trip() {
    for case in cases("messagesFromComputer", 18) {
        let json = text(case, "json");
        let envelope = Envelope::decode(json.as_bytes())
            .unwrap_or_else(|error| panic!("{}: {error}", case["name"]));
        assert_same_json(&envelope.encode(), json);
    }
}

#[test]
fn names_are_cleaned() {
    for case in cases("namesCleaned", 7) {
        let input = text(case, "input");
        assert_eq!(sanitized_name(input, "Mac"), text(case, "output"));
    }
}

#[test]
fn plain_frame_on_the_wire() {
    let case = &VECTORS["plainFrameOnTheWire"];
    let frame = Frame::Plain(text(case, "json").as_bytes().to_vec());
    let wire = bytes(case, "onTheWire");
    assert_eq!(frame.to_wire(), wire);
    assert_eq!(
        Frame::read(&mut wire.as_slice(), limits::FRAME_BYTES).unwrap(),
        Some(frame)
    );
}

#[test]
fn pairing_gives_the_same_values_on_both_sides() {
    for case in cases("pairing", 2) {
        let messages = &case["messages"];
        assert_eq!(messages.as_object().map(|messages| messages.len()), Some(5));
        let phone = PairingClient::new(
            text(case, "deviceID"),
            text(case, "deviceName"),
            Ephemeral::fixed(key(case, "phonePrivateKey"), key(case, "phoneNonce")),
        );
        let computer_keys =
            Ephemeral::fixed(key(case, "computerPrivateKey"), key(case, "computerNonce"));
        assert_eq!(computer_keys.public_key(), &key(case, "computerPublicKey"));

        // The phone asks. Each message is read from the vectors, as if it came from the wire.
        let request = phone.request();
        assert_eq!(request.commitment, bytes(case, "commitment"));
        let request = expect(HandshakeMessage::PairRequest(request), messages);
        let HandshakeMessage::PairRequest(request) = request else {
            unreachable!()
        };
        let computer = PairingServer::new(
            text(case, "macID"),
            text(case, "macName"),
            request,
            computer_keys,
        )
        .unwrap();

        let challenge = expect(
            HandshakeMessage::PairChallenge(computer.challenge()),
            messages,
        );
        let HandshakeMessage::PairChallenge(challenge) = challenge else {
            unreachable!()
        };
        let (reveal, on_phone) = phone.finish(&challenge).unwrap();
        assert_eq!(reveal.public_key, bytes(case, "phonePublicKey"));

        let reveal = expect(HandshakeMessage::PairReveal(reveal), messages);
        let HandshakeMessage::PairReveal(reveal) = reveal else {
            unreachable!()
        };
        let on_computer = computer.finish(&reveal).unwrap();
        expect(HandshakeMessage::PairAwaitingApproval, messages);

        let code = text(case, "code");
        let credential = Secret::new(key(case, "credential"));
        for result in [&on_phone, &on_computer] {
            assert_eq!(result.code(), code);
            assert_eq!(
                result.formatted_code(),
                format!("{} {}", &code[..3], &code[3..])
            );
            assert!(result.credential == credential);
        }
        assert_eq!(on_computer.peer_id, text(case, "deviceID"));
        assert_eq!(on_computer.peer_name, text(case, "deviceName"));
        assert_eq!(on_phone.peer_id, text(case, "macID"));

        let complete = on_computer.completion();
        assert_eq!(complete.confirmation, bytes(case, "confirmation"));
        on_phone.verify(&complete).unwrap();
        expect(HandshakeMessage::PairComplete(complete), messages);
    }
}

#[test]
fn sign_in_and_encrypted_frames_are_the_same_on_both_sides() {
    let case = &VECTORS["authentication"];
    let messages = &case["messages"];
    let (mut phone, mut computer) = sign_in();

    for (index, frame) in cases("phoneToComputerFrames", 3).iter().enumerate() {
        check_frame(frame, index, &mut phone, &mut computer);
    }
    for (index, frame) in cases("computerToPhoneFrames", 3).iter().enumerate() {
        check_frame(frame, index, &mut computer, &mut phone);
    }

    let failure = text(messages, "failure");
    let message = HandshakeMessage::decode(failure.as_bytes()).unwrap();
    assert!(matches!(message, HandshakeMessage::Failure(_)));
    assert_same_json(&message.encode(), failure);
}

#[test]
fn a_wrong_proof_repeated_or_changed_frame_is_refused() {
    let case = &VECTORS["authentication"];
    let (phone_side, computer_side) = auth_sides();
    let (mut response, _) = phone_side.finish(computer_side.challenge()).unwrap();
    response.proof[0] ^= 0xFF;
    assert_eq!(
        computer_side.finish(&response).err(),
        Some(ProtocolError::InvalidProof)
    );

    let mut challenge = computer_side.challenge().clone();
    challenge.proof.pop();
    assert_eq!(
        phone_side.finish(&challenge).err(),
        Some(ProtocolError::InvalidProof)
    );
    challenge.computer_id = text(case, "deviceID").to_owned();
    assert_eq!(
        phone_side.finish(&challenge).err(),
        Some(ProtocolError::UnexpectedPeer)
    );

    let (mut phone, mut computer) = sign_in();
    let first = phone.seal(b"first");
    let second = phone.seal(b"second");
    assert_eq!(computer.open(&second), Err(ProtocolError::ReplayDetected));
    let mut changed = first.clone();
    *changed.last_mut().unwrap() ^= 1;
    assert_eq!(
        computer.open(&changed),
        Err(ProtocolError::DecryptionFailed)
    );
    assert_eq!(
        computer.open(&first[..23]),
        Err(ProtocolError::DecryptionFailed)
    );
    // None of the refused frames moved the counter.
    assert_eq!(computer.open(&first).unwrap(), b"first");
    assert_eq!(computer.open(&first), Err(ProtocolError::ReplayDetected));
    assert_eq!(computer.open(&second).unwrap(), b"second");
}

#[test]
fn tampered_pairing_is_refused() {
    let phone = PairingClient::new("phone", "Phone", Ephemeral::random());
    let server = |request| PairingServer::new("pc", "PC", request, Ephemeral::random());
    let malformed = |detail: &str| Some(ProtocolError::Malformed(detail.to_owned()));

    let mut request = phone.request();
    request.device_id = String::new();
    assert_eq!(
        server(request).err(),
        malformed("Invalid device identifier.")
    );
    let mut request = phone.request();
    request.commitment.pop();
    assert_eq!(server(request).err(), malformed("Invalid commitment."));

    let computer = server(phone.request()).unwrap();
    let (reveal, result) = phone.finish(&computer.challenge()).unwrap();
    let mut other = reveal.clone();
    other.nonce[0] ^= 1;
    assert_eq!(
        computer.finish(&other).err(),
        Some(ProtocolError::CommitmentMismatch)
    );
    other.nonce.pop();
    assert_eq!(computer.finish(&other).err(), malformed("Invalid nonce."));
    let mut other = reveal.clone();
    other.public_key = vec![0; 32];
    assert_eq!(
        computer.finish(&other).err(),
        malformed("Invalid public key.")
    );

    let mut complete = computer.finish(&reveal).unwrap().completion();
    complete.confirmation[31] ^= 1;
    assert_eq!(result.verify(&complete), Err(ProtocolError::InvalidProof));
}

/// Checks a message we made against the vectors and returns the vector's version of it.
fn expect(ours: HandshakeMessage, messages: &Value) -> HandshakeMessage {
    let expected = text(messages, ours.step());
    assert_same_json(&ours.encode(), expected);
    let read = HandshakeMessage::decode(expected.as_bytes()).unwrap();
    assert_eq!(read, ours);
    read
}

fn auth_sides() -> (AuthClient, AuthServer) {
    let case = &VECTORS["authentication"];
    let credential = Secret::new(key(case, "credential"));
    let phone = AuthClient::new(
        text(case, "deviceID"),
        text(case, "macID"),
        credential.clone(),
        Ephemeral::fixed(key(case, "phonePrivateKey"), key(case, "phoneNonce")),
    );
    let hello = expect(
        HandshakeMessage::AuthHello(phone.hello()),
        &case["messages"],
    );
    let HandshakeMessage::AuthHello(hello) = hello else {
        unreachable!()
    };
    let computer = AuthServer::new(
        text(case, "macID"),
        "Test Computer",
        &hello,
        &credential,
        Ephemeral::fixed(key(case, "computerPrivateKey"), key(case, "computerNonce")),
    )
    .unwrap();
    (phone, computer)
}

/// Signs in with the fixed keys and checks both proofs on the way.
fn sign_in() -> (SecureChannel, SecureChannel) {
    let case = &VECTORS["authentication"];
    let messages = &case["messages"];
    let (phone, computer) = auth_sides();
    let challenge = computer.challenge().clone();
    assert_eq!(challenge.public_key, bytes(case, "computerPublicKey"));
    assert_eq!(challenge.proof, bytes(case, "computerProof"));
    expect(HandshakeMessage::AuthChallenge(challenge.clone()), messages);

    let (response, phone_channel) = phone.finish(&challenge).unwrap();
    assert_eq!(response.proof, bytes(case, "phoneProof"));
    let computer_channel = computer.finish(&response).unwrap();
    expect(HandshakeMessage::AuthResponse(response), messages);
    (phone_channel, computer_channel)
}

fn check_frame(
    case: &Value,
    index: usize,
    sender: &mut SecureChannel,
    receiver: &mut SecureChannel,
) {
    assert_eq!(case["counter"].as_u64(), Some(index as u64));
    let plaintext = text(case, "plaintext").as_bytes();
    let sealed = sender.seal(plaintext);
    assert_eq!(sealed, bytes(case, "frame"));
    assert_eq!(receiver.open(&sealed).unwrap(), plaintext);

    let wire = bytes(case, "onTheWire");
    let frame = Frame::Encrypted(sealed);
    assert_eq!(frame.to_wire(), wire);
    assert_eq!(
        Frame::read(&mut wire.as_slice(), limits::COMMAND_FRAME_BYTES).unwrap(),
        Some(frame)
    );
}
