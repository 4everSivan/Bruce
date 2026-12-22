use super::*;

/// C253: 旧版 rollout 的回退去重键必须把 cache_creation 也加回原始输入，
/// 否则带缓存写入的记录会与解析期生成的键分叉。
#[test]
fn legacy_dedupe_fallback_restores_cache_creation() {
    let observation = CachedUsageObservation {
        dedupe_key: None,
        timestamp_millis: 1_000,
        model: None,
        provider_id: None,
        input: 100,
        output: 10,
        cache_read: 30,
        cache_creation: 20,
        cache_creation_1h: 0,
        project: None,
        timing: None,
    };
    assert_eq!(
        observation_dedupe_key(&observation).as_ref(),
        "t:1000:150:30:10"
    );
}

fn observation(dedupe_key: &str, provider_id: Option<&str>) -> CachedUsageObservation {
    CachedUsageObservation {
        dedupe_key: Some(dedupe_key.to_owned()),
        timestamp_millis: 1_000,
        model: Some("gpt-6.2".to_owned()),
        provider_id: provider_id.map(str::to_owned),
        input: 100,
        output: 10,
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        project: None,
        timing: None,
    }
}

#[test]
fn merge_codex_copies_fills_provider_from_preferred_copy() {
    let primary = vec![observation("r:r1", None)];
    let second = vec![observation("r:r1", Some("openai"))];
    let third = vec![observation("r:r1", Some("anthropic"))];
    let copies: Vec<&[CachedUsageObservation]> = vec![&primary, &second, &third];
    let (merged, diverged) = merge_codex_copies(&copies);
    assert!(!diverged, "equal totals with same timing do not diverge");
    assert_eq!(merged.len(), 1);
    assert_eq!(merged[0].1, Some("openai"));

    let primary_with_provider = vec![observation("r:r1", Some("google"))];
    let copies: Vec<&[CachedUsageObservation]> = vec![&primary_with_provider, &second];
    let (merged, _) = merge_codex_copies(&copies);
    assert_eq!(merged[0].1, Some("google"));

    let primary_empty = vec![observation("r:r1", None)];
    let second_empty = vec![observation("r:r1", None)];
    let third_has = vec![observation("r:r1", Some("anthropic"))];
    let copies: Vec<&[CachedUsageObservation]> = vec![&primary_empty, &second_empty, &third_has];
    let (merged, _) = merge_codex_copies(&copies);
    assert_eq!(merged[0].1, Some("anthropic"));
}

#[test]
fn codex_file_entry_wire_interns_providers() {
    let entry = CodexFileEntry {
        size: 10,
        modified_ns: 20,
        device: 30,
        inode: 40,
        observations: vec![
            observation("r:r1", Some("openai")),
            observation("r:r2", Some("openai")),
            observation("r:r3", None),
        ],
        counter_resets: 0,
        usage_probe: UsageProbe::default(),
    };
    let wire = serde_json::to_value(&entry).unwrap();
    assert_eq!(wire["providers"], serde_json::json!(["openai"]));
    assert_eq!(wire["observations"][0]["p"], 0);
    assert_eq!(wire["observations"][1]["p"], 0);
    assert!(wire["observations"][2].get("p").is_none());
    assert!(wire["observations"][0].get("provider_id").is_none());
    let restored: CodexFileEntry = serde_json::from_value(wire).unwrap();
    assert_eq!(restored, entry);
    assert_eq!(CODEX_FILE_CACHE_SCHEMA, 6);
}
