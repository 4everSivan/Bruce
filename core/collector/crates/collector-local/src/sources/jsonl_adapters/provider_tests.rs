use super::*;

fn window() -> CollectionWindow {
    CollectionWindow::from_context(
        &serde_json::from_value(serde_json::json!({
            "now": "2026-07-28T12:00:00+08:00",
            "timezone": "Asia/Shanghai",
            "days": 3
        }))
        .unwrap(),
    )
    .unwrap()
}

fn payload(provider: Option<&str>, timestamp: i64, input: u64) -> CachedFilePayload {
    CachedFilePayload {
        project: None,
        observations: vec![JsonlObservation {
            dedupe_key: Some(1),
            timestamp_millis: timestamp,
            model: Some("claude-opus-5-5".to_owned()),
            provider_id: provider.map(str::to_owned),
            input,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            timing: None,
        }],
        probe: UsageProbe::default(),
        adapter_state: None,
    }
}

fn merged_provider(
    payloads: &[CachedFilePayload],
    order: [usize; 3],
    rule: DedupeRule,
) -> Option<String> {
    let mut aggregator = DedupedAggregator::new(&window(), rule);
    for index in order {
        aggregator.absorb(&payloads[index]);
    }
    let (_, requests, _, _) = aggregator.finish().unwrap();
    assert_eq!(requests.rows.len(), 1);
    requests.rows[0].provider_id.clone()
}

const PERMUTATIONS: [[usize; 3]; 6] = [
    [0, 1, 2],
    [0, 2, 1],
    [1, 0, 2],
    [1, 2, 0],
    [2, 0, 1],
    [2, 1, 0],
];

#[test]
fn cross_file_provider_merge_is_order_independent() {
    let base = 1_785_211_200_000_i64;
    let newer_wins = [
        payload(Some("anthropic"), base + 100, 10),
        payload(Some("openai"), base + 200, 10),
        payload(Some("google"), base + 200, 5),
    ];
    let lexical_tie = [
        payload(Some("openai"), base + 100, 10),
        payload(Some("anthropic"), base + 100, 10),
        payload(None, base + 100, 10),
    ];
    let empty_never_overwrites = [
        payload(Some("anthropic"), base + 10, 1),
        payload(None, base + 500, 999),
        payload(None, base + 900, 100),
    ];
    for rule in [DedupeRule::FieldMaxLastSeen, DedupeRule::LargestTotal] {
        for order in PERMUTATIONS {
            assert_eq!(
                merged_provider(&newer_wins, order, rule).as_deref(),
                Some("openai")
            );
            assert_eq!(
                merged_provider(&lexical_tie, order, rule).as_deref(),
                Some("anthropic")
            );
            assert_eq!(
                merged_provider(&empty_never_overwrites, order, rule).as_deref(),
                Some("anthropic")
            );
        }
    }
}

#[test]
fn cached_file_payload_interns_providers() {
    let mut payload = payload(None, 100, 10);
    payload.observations.push(JsonlObservation {
        dedupe_key: Some(2),
        timestamp_millis: 200,
        model: Some("claude-opus-5-5".to_owned()),
        provider_id: Some("anthropic".to_owned()),
        input: 20,
        output: 0,
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        timing: None,
    });
    payload.observations[0].provider_id = Some("anthropic".to_owned());
    let wire = serde_json::to_value(&payload).unwrap();
    assert_eq!(wire["providers"], serde_json::json!(["anthropic"]));
    assert_eq!(wire["observations"][0]["p"], 0);
    assert_eq!(wire["observations"][1]["p"], 0);
    assert!(wire["observations"][0].get("provider_id").is_none());
    let restored: CachedFilePayload = serde_json::from_value(wire).unwrap();
    assert_eq!(restored, payload);
}

#[test]
fn compact_usage_stays_copy_and_cache_versions_are_targeted() {
    fn assert_copy<T: Copy>() {}
    assert_copy::<CompactUsage>();
    assert_eq!(CLAUDE_PARSER_VERSION, 4);
    assert_eq!(JSONL_CACHE_PARSER_VERSION, 2);
    assert_eq!(GROK_PARSER_VERSION, 3);
    let window = window();
    let cache_root = Path::new("/tmp/bruce-cache");
    assert_eq!(
        jsonl_cache_config(cache_root, "claude-code", &window).parser_version,
        4,
        "only Claude parser version advances"
    );
    for source_id in ["kimi-work", "kimi-code-cli", "codebuddy", "pi"] {
        assert_eq!(
            jsonl_cache_config(cache_root, source_id, &window).parser_version,
            2,
            "{source_id} cache should not rebuild with Claude provider change"
        );
    }
    assert_eq!(
        jsonl_cache_config(cache_root, "grok", &window).parser_version,
        3
    );
}

#[test]
fn cached_file_payload_without_providers_keeps_backward_compatible_defaults() {
    let legacy: CachedFilePayload =
        serde_json::from_value(serde_json::json!({"observations":[{"t":1,"i":2}]})).unwrap();
    assert_eq!(legacy.observations.len(), 1);
    assert_eq!(legacy.observations[0].provider_id, None);
    assert_eq!(legacy.observations[0].input, 2);
}
