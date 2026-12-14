use bastion_protocol::commands::Answerer;
use bastion_protocol::pb::{self, TestAnswer, command::Body};
use prost::{Message, encoding};

#[test]
fn e3730_checked_answers_do_not_decode_as_unconditional_answers() -> Result<(), prost::DecodeError> {
    let answer = pb::AnswerTestItem {
        workspace_id: "workspace".into(),
        item_id: "menu".into(),
        answer: TestAnswer::DoesNotWork as i32,
        note: "Réessayer".into(),
    };
    let checked = pb::AnswerCurrentTest {
        answer: Some(answer.clone()),
        expected_item: Some(pb::TestItem {
            id: answer.item_id.clone(),
            title: "Test « Menu »".into(),
            url: "/menu".into(),
            steps: vec!["Ouvrir".into(), "Fermer".into()],
            expect: "Fermé".into(),
            answer: TestAnswer::Open as i32,
            ..Default::default()
        }),
        project_id: "project".into(),
        branch: "feature/menu".into(),
        workspace_created_ms: 10,
        progress_updated_ms: 20,
    };
    for (body, name, tag) in [
        (Body::AnswerTestItem(answer), "answer_test_item", 160),
        (Body::AnswerCurrentTest(checked), "answer_current_test", 360),
    ] {
        let rule = body.rule();
        assert_eq!(rule.name, name);
        assert_eq!(rule.protocol, 2);
        assert_eq!(rule.answerer, Answerer::Engine);
        assert!(rule.app_only && !rule.beside && !rule.stored && !rule.registry_stored);
        let command = pb::Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, tag);
        assert_eq!(pb::Command::decode(bytes.as_slice())?, command);
    }
    Ok(())
}
