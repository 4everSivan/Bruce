use super::*;
use std::collections::BTreeMap;

/// C260: 指纹只随生效口径变化 —— 同内容不同实例相同, 覆盖或基线改动即变化。
#[test]
fn pricing_fingerprint_is_stable_and_sensitive() {
    let baseline = PricingTable::default().fingerprint();
    assert_eq!(baseline, PricingTable::default().fingerprint());

    let overrides = HashMap::from([(
        "gpt-5.4".to_owned(),
        ModelPricingOverride {
            input_price_per_million: Some(9.0),
            ..ModelPricingOverride::default()
        },
    )]);
    let adjusted = PricingTable::new(overrides.clone()).fingerprint();
    assert_ne!(baseline, adjusted, "覆盖项必须改变指纹");
    assert_eq!(adjusted, PricingTable::new(overrides).fingerprint());

    let mut catalog = builtin_catalog().to_vec();
    catalog[0].input += 1.0;
    let customized = PricingTable::with_catalog(&catalog, HashMap::new()).fingerprint();
    assert_ne!(PricingTable::default().fingerprint(), customized);
}

#[test]
fn prefix_resolution_is_deterministic_and_prefers_the_most_specific_base() {
    let table = PricingTable::default();
    // 两个目录键都是模型名前缀: 取最长的 gpt-5.4-mini, 而不是遍历顺序碰到的 gpt-5.4
    let rule = table.resolve("gpt-5.4-mini-2026").unwrap();
    assert_eq!(rule.input_price_per_million, 0.15);
    let rule = table.resolve("openai/o1-mini-preview").unwrap();
    assert_eq!(rule.input_price_per_million, 1.10);
    // 反复解析结果恒定 (不同 PricingTable 实例的 HashMap 哈希种子不同)
    for _ in 0..16 {
        let fresh = PricingTable::default();
        assert_eq!(
            fresh
                .resolve("gpt-5.4-mini-2026")
                .unwrap()
                .input_price_per_million,
            0.15
        );
        assert_eq!(
            fresh.resolve("glm-5").map(|r| r.input_price_per_million),
            table.resolve("glm-5").map(|r| r.input_price_per_million),
        );
    }
}

#[test]
fn cache_savings_price_cache_reads_against_the_input_rate() {
    let table = PricingTable::default();
    let rule = table.resolve("k3-agent").unwrap();
    let bucket = TokenBucket {
        input: 0,
        output: 0,
        cache_read: 1_000_000,
        cache_creation: 0,
        cache_creation_1h: 0,
        total: 1_000_000,
        ..Default::default()
    };
    // (3.00 − 0.30) USD / 1M
    assert!((table.calculate_cache_savings(&bucket, &rule) - 2.70).abs() < 1e-9);
}

#[test]
fn builtin_pricing_resolves_and_calculates_cost() {
    let table = PricingTable::default();
    let rule = table.resolve("k3-agent").expect("k3-agent should exist");
    assert_eq!(rule.input_price_per_million, 3.0);
    assert_eq!(rule.output_price_per_million, 15.0);
    assert_eq!(rule.cache_read_price_per_million, Some(0.30));

    let mut bucket = TokenBucket::default();
    bucket.add(1_000_000, 100_000, 500_000, 0);
    let cost = table.calculate_cost(&bucket, &rule);
    // input: 1M * 3.0 = 3.0
    // output: 0.1M * 15.0 = 1.5
    // cache: 0.5M * 0.30 = 0.15
    // total: 4.65
    assert!((cost - 4.65).abs() < 1e-6);
}

/// C248 / C280: 2026-11 新增 Gemini 3.5–4 / GPT-6.2 与 2026-12 到期后恢复标准价的
/// Gemini 4 Argon / Carbon 必须随内置价卡可解析并按现行价计费。
#[test]
fn builtin_pricing_includes_2026_11_models() {
    let table = PricingTable::default();
    let cases = [
        ("gpt-6.2-sol", 2.0, 10.0, 0.10),
        ("gpt-6.2-astra", 8.0, 40.0, 0.40),
        // C280: 介绍价 2026-11-30 到期，恢复标准价 4/20/0.2
        ("gemini-4-argon", 4.0, 20.0, 0.20),
        ("gemini-4-carbon", 4.0, 20.0, 0.20),
        ("gemini-4-hydrogen", 1.5, 7.5, 0.075),
        ("gemini-4-neon", 3.0, 15.0, 0.15),
        ("gemini-3.8-flash", 0.75, 3.75, 0.075),
        ("gemini-3.5-flash", 1.5, 9.0, 0.15),
        ("gemini-3.5-flash-lite", 0.3, 2.5, 0.03),
    ];
    for (model, input, output, cache_read) in cases {
        let rule = table
            .resolve(model)
            .unwrap_or_else(|| panic!("{model} 应存在于内置价卡"));
        assert_eq!(rule.input_price_per_million, input, "{model} input");
        assert_eq!(rule.output_price_per_million, output, "{model} output");
        assert_eq!(
            rule.cache_read_price_per_million,
            Some(cache_read),
            "{model} cache read"
        );
    }

    let rule = table.resolve("gemini-4-argon").unwrap();
    let mut bucket = TokenBucket::default();
    bucket.add(1_000_000, 1_000_000, 0, 0);
    // input 1M * 4.0 + output 1M * 20.0
    assert!((table.calculate_cost(&bucket, &rule) - 24.0).abs() < 1e-9);

    let gpt = table.resolve("gpt-6.2-sol").unwrap();
    assert_eq!(gpt.cache_write_multiplier, Some(1.25));
    assert_eq!(gpt.cache_write_1h_multiplier, Some(2.0));
}

#[test]
fn pricing_overrides_take_precedence() {
    let mut overrides = HashMap::new();
    overrides.insert(
        "k3-agent".to_string(),
        ModelPricingOverride {
            input_price_per_million: Some(1.0),
            output_price_per_million: None,
            cache_read_price_per_million: None,
            currency: None,
            note: Some("Custom contract".to_string()),
        },
    );
    let table = PricingTable::new(overrides);
    let rule = table.resolve("k3-agent").expect("k3-agent should exist");
    assert_eq!(rule.input_price_per_million, 1.0); // overridden
    assert_eq!(rule.output_price_per_million, 15.0); // inherited from builtin
    assert_eq!(rule.note, Some("Custom contract".to_string()));
}

#[test]
fn normalized_model_matching() {
    let table = PricingTable::default();
    let rule = table
        .resolve("openai/gpt-5.6-luna")
        .expect("should resolve prefix");
    assert_eq!(rule.input_price_per_million, 0.20);
}

#[test]
fn jev_pricing_resolves_and_calculates_cost() {
    let table = PricingTable::default();
    let rule = table
        .resolve("jev-latest")
        .expect("jev-latest should exist");
    assert_eq!(rule.input_price_per_million, 0.042);
    assert_eq!(rule.output_price_per_million, 0.0);
    assert_eq!(rule.cache_read_price_per_million, None);

    let mut bucket = TokenBucket::default();
    bucket.add(1_000_000, 500_000, 0, 0);
    let cost = table.calculate_cost(&bucket, &rule);
    // input: 1M * 0.042 = 0.042
    // output: 0.5M * 0.0 = 0.0
    // total: 0.042
    assert!((cost - 0.042).abs() < 1e-6);
}

#[test]
fn cline_pass_pricing_resolves_and_calculates_cost() {
    let table = PricingTable::default();
    // 真实采集串: ZCode 将 cline-pass/* 原样写入 model_id, 依赖 normalize 剥离前缀后精确命中
    let rule = table
        .resolve("cline-pass/deepseek-v4.1-flash")
        .expect("cline-pass/deepseek-v4.1-flash should resolve");
    assert_eq!(rule.input_price_per_million, 0.30);
    assert_eq!(rule.output_price_per_million, 1.20);
    assert_eq!(rule.cache_read_price_per_million, Some(0.006));

    let mut bucket = TokenBucket::default();
    bucket.add(1_000_000, 100_000, 500_000, 0);
    let cost = table.calculate_cost(&bucket, &rule);
    // input: 1M * 0.30 = 0.30
    // output: 0.1M * 1.20 = 0.12
    // cache: 0.5M * 0.006 = 0.003
    // total: 0.423
    assert!((cost - 0.423).abs() < 1e-6);

    // 其余新增档位逐一可解析 (含多段 slug 与带点号 slug)
    for (model, input, output) in [
        ("cline-pass/kimi-k3", 3.00, 15.00),
        ("cline-pass/mimo-v2.5", 0.14, 0.28),
        ("cline-pass/mimo-v2.5-pro", 1.74, 3.48),
        ("cline-pass/minimax-m3", 0.30, 1.20),
        ("cline-pass/muse-spark-1.3-contributor", 0.10, 0.20),
        ("cline-pass/qwen3.8-max", 2.00, 6.00),
        ("cline-pass/qwen3.7-max", 2.50, 7.50),
        ("cline-pass/qwen3.7-plus", 0.40, 1.60),
        ("cline-pass/glm-5.3", 1.40, 4.40),
    ] {
        let rule = table
            .resolve(model)
            .unwrap_or_else(|| panic!("{model} should resolve"));
        assert_eq!(rule.input_price_per_million, input, "{model} input");
        assert_eq!(rule.output_price_per_million, output, "{model} output");
    }
}

#[test]
fn cline_pass_entries_do_not_shadow_existing_models() {
    let table = PricingTable::default();
    // deepseek-v4.1-flash (ClinePass) 与既有 deepseek-v4-flash 双向前缀均不等, 不得互相劫持
    let legacy = table
        .resolve("deepseek-v4-flash")
        .expect("deepseek-v4-flash should exist");
    assert_eq!(legacy.input_price_per_million, 0.15);
    assert_eq!(legacy.cache_read_price_per_million, Some(0.003));
    // glm-5.3-flash 保持 Zhipu 既有条目 (cache 0.015), 未被 ClinePass 区块覆盖
    let glm = table
        .resolve("glm-5.3-flash")
        .expect("glm-5.3-flash should exist");
    assert_eq!(glm.cache_read_price_per_million, Some(0.015));
}

#[test]
fn deepseek_flash_legacy_name_priced_official_tier() {
    // C073: 官方 API 旧命名 deepseek-flash 按 V4 Flash 档计价,
    // 且不劫持也不并入 v4.1 (ClinePass 档) 与 v4-flash 的解析。
    let table = PricingTable::default();
    let rule = table
        .resolve("deepseek-flash")
        .expect("deepseek-flash should resolve");
    assert_eq!(rule.input_price_per_million, 0.15);
    assert_eq!(rule.output_price_per_million, 0.60);
    assert_eq!(rule.cache_read_price_per_million, Some(0.003));

    let v41 = table
        .resolve("deepseek-v4.1-flash")
        .expect("deepseek-v4.1-flash should stay on ClinePass tier");
    assert_eq!(v41.input_price_per_million, 0.30);

    let mut bucket = TokenBucket::default();
    bucket.add(1_299_047, 190_062, 138_345_856, 0);
    // 实机 2026-10 旧命名桶: input 1.3M + output 0.19M + cache 138.3M
    // input: 1.299047 * 0.15 = 0.19486
    // output: 0.190062 * 0.60 = 0.11404
    // cache: 138.345856 * 0.003 = 0.41504
    // total ≈ 0.72393
    let cost = table.calculate_cost(&bucket, &rule);
    assert!((cost - 0.723_936).abs() < 1e-4, "cost = {cost}");
}

/// C107 / C280: Claude 单价按 Anthropic 官方校正; 新代型号不得被旧行反向前缀劫持。
#[test]
fn claude_rows_match_anthropic_list_prices() {
    let table = PricingTable::default();
    let opus55 = table.resolve("claude-opus-5-5").unwrap();
    assert_eq!(
        (
            opus55.input_price_per_million,
            opus55.output_price_per_million,
            opus55.cache_read_price_per_million
        ),
        (4.0, 20.0, Some(0.20))
    );
    let opus5 = table.resolve("claude-opus-5").unwrap();
    assert_eq!(opus5.input_price_per_million, 5.0, "Opus 5 走自身行");
    let fable = table.resolve("claude-fable-5-1").unwrap();
    assert_eq!(fable.cache_read_price_per_million, Some(0.25));
    let haiku = table.resolve("claude-haiku-5-5").unwrap();
    assert_eq!(haiku.input_price_per_million, 0.10);
    let dated = table.resolve("claude-opus-5-5-20261001").unwrap();
    assert_eq!(
        dated.input_price_per_million, 4.0,
        "带日期后缀取最具体基础型号"
    );

    // C280: 2026-11-09 与 2026-12-21 发布的新代 Claude 及 Sonnet 5.5 缓存读调价。
    for (model, input, output, cache_read) in [
        ("claude-fable-5-2", 8.0, 40.0, 0.20),
        ("claude-mythos-5-2", 8.0, 40.0, 0.20),
        ("claude-opus-5-6", 4.0, 20.0, 0.20),
        ("claude-sonnet-5-6", 2.0, 10.0, 0.10),
        ("claude-sonnet-5-5", 2.0, 10.0, 0.10),
    ] {
        let rule = table
            .resolve(model)
            .unwrap_or_else(|| panic!("{model} 应存在于内置价卡"));
        assert_eq!(rule.input_price_per_million, input, "{model} input");
        assert_eq!(rule.output_price_per_million, output, "{model} output");
        assert_eq!(
            rule.cache_read_price_per_million,
            Some(cache_read),
            "{model} cache read"
        );
    }
    let opus56_dated = table.resolve("claude-opus-5-6-20261221").unwrap();
    assert_eq!(
        (
            opus56_dated.input_price_per_million,
            opus56_dated.output_price_per_million
        ),
        (4.0, 20.0),
        "Opus 5.6 带日期后缀不得落到 Opus 5 / 5.5"
    );
    let sonnet56_dated = table
        .resolve("anthropic/claude-sonnet-5-6-20261221")
        .unwrap();
    assert_eq!(sonnet56_dated.cache_read_price_per_million, Some(0.10));

    for model in [
        "claude-fable-5-2",
        "claude-opus-5-6",
        "claude-opus-5-5",
        "claude-sonnet-5-6",
        "claude-sonnet-5",
        "claude-haiku-4-5",
    ] {
        let rule = table.resolve(model).unwrap();
        assert_eq!(rule.cache_write_multiplier, Some(1.25), "{model}");
        assert_eq!(rule.cache_write_1h_multiplier, Some(2.0), "{model}");
    }
    assert_eq!(
        table.resolve("gpt-5.4").unwrap().cache_write_multiplier,
        None
    );
}

/// C249: resolve_with_key 返回实际命中的价卡键 (内置行优先, 仅覆盖时取覆盖键),
/// 价格与 resolve 完全一致。
#[test]
fn resolve_with_key_reports_the_matched_catalog_row() {
    let mut overrides = HashMap::new();
    overrides.insert(
        "claude-opus-5-5".to_string(),
        ModelPricingOverride {
            input_price_per_million: Some(9.0),
            ..Default::default()
        },
    );
    overrides.insert(
        "my-local-model".to_string(),
        ModelPricingOverride {
            input_price_per_million: Some(1.0),
            output_price_per_million: Some(2.0),
            ..Default::default()
        },
    );
    let table = PricingTable::new(overrides);
    for (model, key) in [
        ("claude-opus-5-5-20261001", "claude-opus-5-5"),
        ("anthropic/claude-opus-5-5", "claude-opus-5-5"),
        ("my-local-model", "my-local-model"),
    ] {
        let (matched, pricing) = table.resolve_with_key(model).expect(model);
        assert_eq!(matched, key, "{model}");
        assert_eq!(Some(pricing), table.resolve(model), "{model}");
    }
    assert_eq!(
        table
            .resolve_with_key("claude-opus-5-5")
            .unwrap()
            .1
            .input_price_per_million,
        9.0,
        "override still adjusts the built-in row"
    );
    assert!(table.resolve_with_key("Orchestrator (Neon)").is_none());
}

/// C107: 缓存写入按 TTL 拆分计价 —— Anthropic 5 分钟 1.25×、1 小时 2× 输入单价;
/// 未声明倍率的模型保持按输入单价计 (与改动前一致)。
#[test]
fn cache_writes_are_priced_by_ttl() {
    let table = PricingTable::default();
    let bucket = TokenBucket {
        input: 0,
        output: 0,
        cache_read: 0,
        cache_creation: 1_000_000,
        total: 1_000_000,
        cache_creation_1h: 600_000,
        ..Default::default()
    };
    let opus = table.resolve("claude-opus-5-5").unwrap();
    // 400k × 1.25 × $4 + 600k × 2 × $4 = $2.0 + $4.8
    let cost = table.calculate_cost(&bucket, &opus);
    assert!((cost - 6.8).abs() < 1e-9, "cost = {cost}");

    let gpt = table.resolve("gpt-5.4").unwrap();
    let cost = table.calculate_cost(&bucket, &gpt);
    assert!(
        (cost - 2.5).abs() < 1e-9,
        "非 Anthropic 模型按输入单价: {cost}"
    );

    // 覆盖输入单价时倍率随之生效
    let mut overrides = HashMap::new();
    overrides.insert(
        "claude-opus-5-5".to_owned(),
        ModelPricingOverride {
            input_price_per_million: Some(10.0),
            ..ModelPricingOverride::default()
        },
    );
    let custom = PricingTable::new(overrides);
    let rule = custom.resolve("claude-opus-5-5").unwrap();
    let cost = custom.calculate_cost(&bucket, &rule);
    assert!((cost - 17.0).abs() < 1e-9, "cost = {cost}");
}

/// C108, T19: 价卡目录可解析、键唯一 (大小写不敏感)、单价非负、展示字段齐备。
#[test]
fn catalog_is_well_formed() {
    let file = builtin_catalog_file();
    assert_eq!(file.schema_version, 1);
    assert!(is_valid_updated_at(&file.updated_at));
    assert!(file.validate().is_ok());

    let models = builtin_catalog();
    assert!(models.len() >= 90, "目录行数异常: {}", models.len());
    let mut keys = std::collections::BTreeSet::new();
    for entry in models {
        assert!(
            keys.insert(entry.model.to_lowercase()),
            "重复键 {}",
            entry.model
        );
        assert!(!entry.display_name.is_empty() && !entry.vendor.is_empty());
        assert!(entry.input >= 0.0 && entry.output >= 0.0);
        assert!(entry.cache_read.is_none_or(|price| price >= 0.0));
        if let Some((five_minutes, one_hour)) = entry.cache_write {
            assert!(
                five_minutes >= 1.0 && one_hour >= five_minutes,
                "{}",
                entry.model
            );
        }
    }
    // 计费表与目录同源: 每一行都能按自身键解析回同一单价
    let table = PricingTable::default();
    for entry in models {
        let rule = table.resolve(&entry.model).expect("目录行必须可解析");
        assert_eq!(rule.input_price_per_million, entry.input, "{}", entry.model);
        assert_eq!(
            rule.output_price_per_million, entry.output,
            "{}",
            entry.model
        );
    }

    // C169: 锁定 GPT-6.1 系列模型官方基准单价与缓存读取
    let sol = table
        .resolve("gpt-6.1-sol")
        .expect("gpt-6.1-sol 必须可解析");
    assert_eq!(sol.input_price_per_million, 2.0);
    assert_eq!(sol.output_price_per_million, 10.0);
    assert_eq!(sol.cache_read_price_per_million, Some(0.1));

    let terra = table
        .resolve("gpt-6.1-terra")
        .expect("gpt-6.1-terra 必须可解析");
    assert_eq!(terra.input_price_per_million, 1.0);
    assert_eq!(terra.output_price_per_million, 5.0);
    assert_eq!(terra.cache_read_price_per_million, Some(0.05));

    let luna = table
        .resolve("gpt-6.1-luna")
        .expect("gpt-6.1-luna 必须可解析");
    assert_eq!(luna.input_price_per_million, 0.1);
    assert_eq!(luna.output_price_per_million, 0.5);
    assert_eq!(luna.cache_read_price_per_million, Some(0.01));
}

#[test]
fn parse_and_validate_rejects_malformed_catalogs() {
    // Bad schemaVersion
    let bad_schema = br#"{"schemaVersion": 2, "updatedAt": "2026-10-31", "models": [{"model":"m1","displayName":"M1","vendor":"V1","input":1.0,"output":2.0,"note":"n"}]}"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(bad_schema),
        Err(CatalogValidationError::UnsupportedSchemaVersion(2))
    ));

    // Bad updatedAt
    let bad_date = br#"{"schemaVersion": 1, "updatedAt": "invalid-date", "models": [{"model":"m1","displayName":"M1","vendor":"V1","input":1.0,"output":2.0,"note":"n"}]}"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(bad_date),
        Err(CatalogValidationError::InvalidUpdatedAt(_))
    ));

    // Empty models
    let empty_models = br#"{"schemaVersion": 1, "updatedAt": "2026-10-31", "models": []}"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(empty_models),
        Err(CatalogValidationError::InvalidModelCount)
    ));

    // Duplicate model
    let dup = br#"{"schemaVersion": 1, "updatedAt": "2026-10-31", "models": [
        {"model":"m1","displayName":"M1","vendor":"V1","input":1.0,"output":2.0,"note":"n"},
        {"model":"M1","displayName":"M1 dup","vendor":"V1","input":1.0,"output":2.0,"note":"n"}
    ]}"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(dup),
        Err(CatalogValidationError::DuplicateModel(_))
    ));

    // Negative price
    let neg = br#"{"schemaVersion": 1, "updatedAt": "2026-10-31", "models": [
        {"model":"m1","displayName":"M1","vendor":"V1","input":-1.0,"output":2.0,"note":"n"}
    ]}"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(neg),
        Err(CatalogValidationError::InvalidModel(_))
    ));

    // Non-finite price
    let nan = br#"{"schemaVersion": 1, "updatedAt": "2026-10-31", "models": [
        {"model":"m1","displayName":"M1","vendor":"V1","input":1.0,"output":null,"note":"n"}
    ]}"#;
    assert!(CatalogFile::parse_and_validate(nan).is_err());
}

#[test]
fn anti_rollback_version_comparison() {
    assert_eq!(
        compare_updated_at("2026-10-31", "2026-10-31"),
        std::cmp::Ordering::Equal
    );
    assert_eq!(
        compare_updated_at("2026-10-30", "2026-10-31"),
        std::cmp::Ordering::Less
    );
    assert_eq!(
        compare_updated_at("2026-11-01", "2026-10-31"),
        std::cmp::Ordering::Greater
    );
    assert_eq!(
        compare_updated_at("2026-10-31", "2026-10-31.1"),
        std::cmp::Ordering::Less
    );
    assert_eq!(
        compare_updated_at("2026-10-31.2", "2026-10-31.10"),
        std::cmp::Ordering::Less
    );

    let file = CatalogFile {
        schema_version: 1,
        updated_at: "2026-10-30".to_string(),
        models: vec![],
    };
    assert!(file.is_older_than("2026-10-31"));
    assert!(!file.is_older_than("2026-10-30"));
    assert!(!file.is_older_than("2026-10-29"));
}

#[test]
fn pricing_table_with_catalog_and_overrides_priority() {
    let custom_catalog = vec![
        CatalogModel {
            model: "dynamic-model-x".to_string(),
            display_name: "Dynamic Model X".to_string(),
            vendor: "Dynamic".to_string(),
            input: 5.0,
            output: 25.0,
            cache_read: Some(0.5),
            cache_write: None,
            note: "Synced".to_string(),
            listed: true,
            alias_of: None,
            peak: None,
            long_context: None,
        },
        CatalogModel {
            model: "k3-agent".to_string(),
            display_name: "K3 Dynamic".to_string(),
            vendor: "Moonshot Kimi".to_string(),
            input: 2.0, // altered from 3.0
            output: 10.0,
            cache_read: None,
            cache_write: None,
            note: "Synced K3".to_string(),
            listed: true,
            alias_of: None,
            peak: None,
            long_context: None,
        },
    ];

    let mut overrides = HashMap::new();
    overrides.insert(
        "k3-agent".to_string(),
        ModelPricingOverride {
            input_price_per_million: Some(1.23), // User override takes precedence
            ..Default::default()
        },
    );

    let table = PricingTable::with_catalog(&custom_catalog, overrides);

    // 1. Dynamic model resolves
    let dynamic_rule = table
        .resolve("dynamic-model-x")
        .expect("dynamic model should exist");
    assert_eq!(dynamic_rule.input_price_per_million, 5.0);

    // 2. Overrides have higher priority than dynamic catalog
    let k3_rule = table.resolve("k3-agent").expect("k3-agent should exist");
    assert_eq!(k3_rule.input_price_per_million, 1.23); // override
    assert_eq!(k3_rule.output_price_per_million, 10.0); // from dynamic catalog

    // 3. Model not in dynamic catalog does not exist
    assert!(table.resolve("non-existent-model").is_none());
}

fn utc_millis(value: &str) -> i64 {
    chrono::DateTime::parse_from_rfc3339(value)
        .unwrap()
        .timestamp_millis()
}

/// TD-002: DeepSeek V4 Pro 基础档为非峰值价, 峰值样本进入 `peak` 份额并按
/// $1.32/$3.96 计费; 份额从总量扣除, 不得重复计价。
#[test]
fn deepseek_peak_and_off_peak_are_priced_separately() {
    let table = PricingTable::default();
    let rule = table.resolve("deepseek-v4-pro").unwrap();
    assert_eq!(rule.input_price_per_million, 0.66);
    assert_eq!(rule.output_price_per_million, 1.98);
    assert_eq!(
        rule.peak.as_ref().map(|peak| (peak.input, peak.output)),
        Some((1.32, 3.96))
    );

    let peak = table.rate_class("deepseek-v4-pro", utc_millis("2026-08-21T08:00:00Z"), 1_000);
    let off_peak = table.rate_class("deepseek-v4-pro", utc_millis("2026-08-21T20:00:00Z"), 1_000);
    assert_eq!(peak, Some("peak"));
    assert_eq!(off_peak, None);

    let bucket = TokenBucket {
        input: 2_000_000,
        output: 2_000_000,
        total: 4_000_000,
        rate_splits: BTreeMap::from([(
            "peak".to_owned(),
            crate::TokenTally {
                input: 1_000_000,
                output: 1_000_000,
                ..Default::default()
            },
        )]),
        ..Default::default()
    };
    // 非峰值 1M: 0.66 + 1.98; 峰值 1M: 1.32 + 3.96
    let cost = table.calculate_cost(&bucket, &rule);
    assert!((cost - 7.92).abs() < 1e-9, "cost = {cost}");
}

/// TD-002: Qwen3.7 Plus 仅在单请求 input > 256000 时进入 `long` 档。
#[test]
fn qwen_long_context_tier_uses_per_request_input() {
    let table = PricingTable::default();
    let rule = table.resolve("cline-pass/qwen3.7-plus").unwrap();
    assert_eq!(rule.input_price_per_million, 0.40);
    assert_eq!(
        rule.long_context
            .as_ref()
            .map(|tier| (tier.threshold, tier.input, tier.output)),
        Some((256_000, 1.20, 4.80))
    );
    let ts = utc_millis("2026-08-21T08:00:00Z");
    assert_eq!(table.rate_class("qwen3.7-plus", ts, 256_000), None);
    assert_eq!(
        table.rate_class("cline-pass/qwen3.7-plus", ts, 256_001),
        Some("long")
    );

    let bucket = TokenBucket {
        input: 2_000_000,
        output: 2_000_000,
        total: 4_000_000,
        rate_splits: BTreeMap::from([(
            "long".to_owned(),
            crate::TokenTally {
                input: 1_000_000,
                output: 1_000_000,
                ..Default::default()
            },
        )]),
        ..Default::default()
    };
    // 短上下文 1M: 0.40 + 1.60; 长上下文 1M: 1.20 + 4.80
    let cost = table.calculate_cost(&bucket, &rule);
    assert!((cost - 8.0).abs() < 1e-9, "cost = {cost}");
}

/// C253: 归一化为空的模型名不得命中任意价卡键 (旧实现 `starts_with("")` 恒真,
/// 会匹配到最短键并误计费)。
#[test]
fn empty_normalized_model_never_matches_a_catalog_row() {
    let table = PricingTable::default();
    for raw in ["", "openai/", "[fast]", "   "] {
        assert!(
            table.resolve(raw).is_none(),
            "归一化为空的模型不得命中任意价卡行: {raw:?}"
        );
    }
}

/// C253: 分档规则来自活动 `PricingTable`，热更新的峰谷/长上下文档必须生效。
#[test]
fn tiered_rate_class_follows_the_active_catalog() {
    let peak = utc_millis("2026-08-21T08:00:00Z");
    let off_peak = utc_millis("2026-08-21T20:00:00Z");
    let custom = vec![CatalogModel {
        model: "dynamic-tiered".to_string(),
        display_name: "Dynamic Tiered".to_string(),
        vendor: "Dynamic".to_string(),
        input: 1.0,
        output: 2.0,
        cache_read: None,
        cache_write: None,
        note: "Synced".to_string(),
        listed: true,
        alias_of: None,
        peak: Some(PeakPricing {
            input: 2.0,
            output: 4.0,
            cache_read: None,
            start_minute_utc: 0,
            end_minute_utc: 720,
        }),
        long_context: Some(LongContextPricing {
            threshold: 200_000,
            input: 1.5,
            output: 3.0,
            cache_read: None,
        }),
    }];
    let table = PricingTable::with_catalog(&custom, HashMap::new());
    assert_eq!(
        table.rate_class("dynamic-tiered", peak, 1_000),
        Some("peak")
    );
    assert_eq!(
        table.rate_class("dynamic-tiered", peak, 200_001),
        Some("peak_long")
    );
    assert_eq!(
        table.rate_class("dynamic-tiered", off_peak, 200_001),
        Some("long")
    );
    assert_eq!(table.rate_class("dynamic-tiered", off_peak, 1_000), None);
    // 内置价卡没有该模型：默认价卡不会凭空给出分档。
    assert_eq!(
        PricingTable::default().rate_class("dynamic-tiered", peak, 1_000),
        None
    );
}

/// TD-002: 峰值窗口按 UTC `[00:30, 16:30)` 判定, 边界分钟不越界。
#[test]
fn rate_class_windows_cover_utc_boundaries() {
    let table = PricingTable::default();
    let cases = [
        ("2026-08-21T00:00:00Z", None),
        ("2026-08-21T00:29:00Z", None),
        ("2026-08-21T00:30:00Z", Some("peak")),
        ("2026-08-21T16:29:00Z", Some("peak")),
        ("2026-08-21T16:30:00Z", None),
        ("2026-08-21T23:59:00Z", None),
    ];
    for (timestamp, expected) in cases {
        assert_eq!(
            table.rate_class("deepseek-v4-pro", utc_millis(timestamp), 1),
            expected,
            "{timestamp}"
        );
    }
}

/// C289: 采集端计价联动覆盖空格/下划线/云点前缀/点横杠版本号/部署修饰词, 并拦截跨档错价。
#[test]
fn c289_pricing_resolves_normalized_variants_without_cross_tier_leak() {
    let table = PricingTable::default();
    for variant in [
        "DeepSeek V4.1 Flash",
        "deepseek_v4.1_flash",
        "deepseek-v4.1-flash:1214-cloud",
        "deepseek-v4.1-flash-cloud-fast",
        "DeepSeek V4.1 Flash (Cloud)",
        "cline-pass/deepseek-v4-1-flash-hk-vip",
    ] {
        let rule = table
            .resolve(variant)
            .unwrap_or_else(|| panic!("{variant} 必须命中 deepseek-v4.1-flash 单价"));
        assert_eq!(rule.input_price_per_million, 0.30, "{variant}");
        assert_eq!(rule.output_price_per_million, 1.20, "{variant}");
    }

    for variant in [
        "claude-opus-5.5",
        "us.anthropic.claude-opus-5-5-20251101-v1:0",
        "anthropic.claude-opus-5.5@20251101",
        "claude-opus-5-5-fast",
    ] {
        let rule = table
            .resolve(variant)
            .unwrap_or_else(|| panic!("{variant} 必须命中 claude-opus-5-5 单价"));
        let base = table.resolve("claude-opus-5-5").unwrap();
        assert_eq!(rule.input_price_per_million, base.input_price_per_million);
    }

    // 未入库轻量档或未来子版本不得误套高价主模型单价
    for unpriced in [
        "deepseek-v4.1-flash-lite",
        "gpt-5.4-lite",
        "gpt-5.4-nano",
        "claude-opus-5-7",
    ] {
        assert!(
            table.resolve(unpriced).is_none(),
            "{unpriced} 不得误套其他定位档单价"
        );
    }
}

/// C289: pricingValidate 校验 aliasOf 约束 (仅 listed=false 允许, 目标必须为 listed 模型)。
#[test]
fn c289_catalog_validates_alias_of_rules() {
    let valid = r#"{
        "schemaVersion": 1,
        "updatedAt": "2026-12-25.1",
        "models": [
            {"model": "m-base", "displayName": "M Base", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": ""},
            {"model": "m-old", "displayName": "M Old", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": "", "listed": false, "aliasOf": "m-base"}
        ]
    }"#;
    assert!(CatalogFile::parse_and_validate(valid.as_bytes()).is_ok());

    let listed_with_alias = r#"{
        "schemaVersion": 1,
        "updatedAt": "2026-12-25.1",
        "models": [
            {"model": "m-base", "displayName": "M Base", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": ""},
            {"model": "m-bad", "displayName": "M Bad", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": "", "listed": true, "aliasOf": "m-base"}
        ]
    }"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(listed_with_alias.as_bytes()),
        Err(CatalogValidationError::InvalidModel(_))
    ));

    let missing_target = r#"{
        "schemaVersion": 1,
        "updatedAt": "2026-12-25.1",
        "models": [
            {"model": "m-old", "displayName": "M Old", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": "", "listed": false, "aliasOf": "m-missing"}
        ]
    }"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(missing_target.as_bytes()),
        Err(CatalogValidationError::InvalidModel(_))
    ));

    let chained_alias = r#"{
        "schemaVersion": 1,
        "updatedAt": "2026-12-25.1",
        "models": [
            {"model": "m-base", "displayName": "M Base", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": ""},
            {"model": "m-mid", "displayName": "M Mid", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": "", "listed": false, "aliasOf": "m-base"},
            {"model": "m-old", "displayName": "M Old", "vendor": "V", "input": 1, "output": 2, "cacheRead": null, "note": "", "listed": false, "aliasOf": "m-mid"}
        ]
    }"#;
    assert!(matches!(
        CatalogFile::parse_and_validate(chained_alias.as_bytes()),
        Err(CatalogValidationError::InvalidModel(_))
    ));
}

/// C333: 2026-12-29 价卡更新锁定本机未定价模型与新发布主流模型单价、缓存写倍率、
/// 长上下文分档及防跨档误匹配边界。
#[test]
fn c333_pricing_catalog_2026_12_29_models_and_tiers() {
    assert_eq!(builtin_updated_at(), "2026-12-29.1");
    let table = PricingTable::default();

    for (model, input, output, cache_read) in [
        ("kimi-k3.2-flash", 0.30, 1.20, 0.006),
        ("kimi-k3.1-pro", 2.0, 10.0, 0.20),
        ("kimi-k3.1-pro-highspeed", 4.0, 20.0, 0.20),
        ("gpt-6.3-astra", 8.0, 40.0, 0.40),
        ("gpt-5.5", 5.0, 30.0, 0.50),
        ("gemini-helium", 1.5, 7.5, 0.075),
        ("gemini-4-helium", 1.5, 7.5, 0.075),
        ("glm-5.4", 1.4, 4.4, 0.26),
        ("GLM-5.4", 1.4, 4.4, 0.26),
        ("zhipu/glm-5.4:cloud", 1.4, 4.4, 0.26),
        ("qwen4-max", 1.5, 4.5, 0.075),
        ("hy4", 0.834, 2.5, 0.042),
        ("hy4-free", 0.834, 2.5, 0.042),
        ("hy4-flash", 0.07, 0.28, 0.003),
        ("hy4-preview", 0.85, 2.55, 0.08),
        ("grok-4.7", 2.0, 6.0, 0.50),
        ("minimax-m4", 0.8, 3.1, 0.05),
        ("mimo-v2.6-pro", 0.435, 0.87, 0.0036),
        ("mimo-v2.6-flash", 0.14, 0.28, 0.0028),
    ] {
        let rule = table
            .resolve(model)
            .unwrap_or_else(|| panic!("{model} 应存在于 2026-12-29 内置价卡"));
        assert_eq!(rule.input_price_per_million, input, "{model} input");
        assert_eq!(rule.output_price_per_million, output, "{model} output");
        assert_eq!(
            rule.cache_read_price_per_million,
            Some(cache_read),
            "{model} cache read"
        );
    }

    // Kimi K3.1 / K3.2 缓存写入 TTL 倍率 (5m 1x / 1h 2x)
    for model in [
        "kimi-k3.2-flash",
        "kimi-k3.1-pro",
        "kimi-k3.1-pro-highspeed",
    ] {
        let rule = table.resolve(model).unwrap();
        assert_eq!(rule.cache_write_multiplier, Some(1.0), "{model} 5m write");
        assert_eq!(
            rule.cache_write_1h_multiplier,
            Some(2.0),
            "{model} 1h write"
        );
    }

    // GPT-6.3 Astra: cacheWrite [1.25, 2] 与 >272K 长上下文分档
    let astra = table.resolve("gpt-6.3-astra").unwrap();
    assert_eq!(astra.cache_write_multiplier, Some(1.25));
    assert_eq!(astra.cache_write_1h_multiplier, Some(2.0));
    assert_eq!(
        astra.long_context.as_ref().map(|tier| (
            tier.threshold,
            tier.input,
            tier.output,
            tier.cache_read
        )),
        Some((272_000, 16.0, 60.0, Some(0.80)))
    );
    let ts = utc_millis("2026-12-29T08:00:00Z");
    assert_eq!(table.rate_class("gpt-6.3-astra", ts, 272_000), None);
    assert_eq!(table.rate_class("gpt-6.3-astra", ts, 272_001), Some("long"));
    let astra_bucket = TokenBucket {
        input: 2_000_000,
        output: 2_000_000,
        total: 4_000_000,
        rate_splits: BTreeMap::from([(
            "long".to_owned(),
            crate::TokenTally {
                input: 1_000_000,
                output: 1_000_000,
                ..Default::default()
            },
        )]),
        ..Default::default()
    };
    // 标准档 1M: 8 + 40 = 48; 长上下文档 1M: 16 + 60 = 76; 合计 124
    assert!((table.calculate_cost(&astra_bucket, &astra) - 124.0).abs() < 1e-9);

    // GPT-5.5 (>272K) 与 Grok 4.7 (>200K) 长上下文分档边界
    assert_eq!(table.rate_class("gpt-5.5", ts, 272_000), None);
    assert_eq!(table.rate_class("gpt-5.5", ts, 272_001), Some("long"));
    assert_eq!(table.rate_class("grok-4.7", ts, 200_000), None);
    assert_eq!(table.rate_class("grok-4.7", ts, 200_001), Some("long"));

    // 未收录定位档与 Antigravity 非公开模式/worker 不得被误匹配
    for unpriced in [
        "gpt-5.5-pro",
        "hy4.1-flash",
        "Orchestrator (Neon)",
        "gemini-flash-worker-agy",
        "gemini-pro-orchestrator-neon",
    ] {
        assert!(
            table.resolve(unpriced).is_none(),
            "{unpriced} 不得误套内置价卡"
        );
    }
}

/// C339: peak_long 组合档费率按浮点精度 1e-9 严格匹配独立手算值:
/// - 同输入异输出/cache_read ($0.142 / 省 $0.028)
/// - 同输入输出异 cache_read ($0.100 / 省 $0.020)
/// - 缺省 10% cache_read (0.12) 胜过显式 0.04 ($0.302，无 $0.008 偏差)
/// - 显式配置 0.0 价格保留不被 10% 缺省覆盖
/// - 撤档、重加与组合档只剩一档
#[test]
fn peak_long_rate_card_matches_hand_calculated_matrix() {
    let table = PricingTable::default();
    let split_bucket = |input: u64, output: u64, cache_read: u64| TokenBucket {
        input,
        output,
        cache_read,
        total: input + output + cache_read,
        rate_splits: BTreeMap::from([(
            "peak_long".to_owned(),
            crate::TokenTally {
                input,
                output,
                cache_read,
                ..Default::default()
            },
        )]),
        ..Default::default()
    };

    // 1. 同输入异输出/cache_read: base (0.40, 1.60, 0.04), peak (0.40, 3.00, 0.08), long (0.40, 5.00, 0.12)
    // 请求 200k input / 10k output / 100k cache_read:
    // cost = 0.2*0.40 + 0.01*5.00 + 0.1*0.12 = 0.080 + 0.050 + 0.012 = 0.142
    // savings = 0.1*(0.40 - 0.12) = 0.028
    let same_input_rule = ModelPricing {
        input_price_per_million: 0.40,
        output_price_per_million: 1.60,
        cache_read_price_per_million: Some(0.04),
        currency: "USD".to_owned(),
        note: None,
        cache_write_multiplier: None,
        cache_write_1h_multiplier: None,
        peak: Some(PeakPricing {
            input: 0.40,
            output: 3.00,
            cache_read: Some(0.08),
            start_minute_utc: 0,
            end_minute_utc: 720,
        }),
        long_context: Some(LongContextPricing {
            threshold: 128_000,
            input: 0.40,
            output: 5.00,
            cache_read: Some(0.12),
        }),
    };
    let b1 = split_bucket(200_000, 10_000, 100_000);
    let cost1 = table.calculate_cost(&b1, &same_input_rule);
    let save1 = table.calculate_cache_savings(&b1, &same_input_rule);
    assert!((cost1 - 0.142).abs() < 1e-9, "cost1 = {cost1}");
    assert!((save1 - 0.028).abs() < 1e-9, "save1 = {save1}");

    // 2. 同输入输出异 cache_read: base 0.04, peak 0.10, long 0.20; 200k / 0 / 100k
    // cost = 0.2*0.40 + 0.1*0.20 = 0.100; savings = 0.1*(0.40 - 0.20) = 0.020
    let same_io_rule = ModelPricing {
        peak: Some(PeakPricing {
            input: 0.40,
            output: 1.60,
            cache_read: Some(0.10),
            start_minute_utc: 0,
            end_minute_utc: 720,
        }),
        long_context: Some(LongContextPricing {
            threshold: 128_000,
            input: 0.40,
            output: 1.60,
            cache_read: Some(0.20),
        }),
        ..same_input_rule.clone()
    };
    let b2 = split_bucket(200_000, 0, 100_000);
    let cost2 = table.calculate_cost(&b2, &same_io_rule);
    let save2 = table.calculate_cache_savings(&b2, &same_io_rule);
    assert!((cost2 - 0.100).abs() < 1e-9, "cost2 = {cost2}");
    assert!((save2 - 0.020).abs() < 1e-9, "save2 = {save2}");

    // 3. 缺省 cache_read (peak input=1.20 -> 0.12) 胜过显式 0.04; 200k / 10k / 100k
    // cost = 0.2*1.20 + 0.01*5.00 + 0.1*0.12 = 0.240 + 0.050 + 0.012 = 0.302
    let default_beats_explicit = ModelPricing {
        peak: Some(PeakPricing {
            input: 1.20,
            output: 3.00,
            cache_read: None,
            start_minute_utc: 0,
            end_minute_utc: 720,
        }),
        long_context: Some(LongContextPricing {
            threshold: 128_000,
            input: 0.40,
            output: 5.00,
            cache_read: Some(0.04),
        }),
        ..same_input_rule.clone()
    };
    let cost3 = table.calculate_cost(&b1, &default_beats_explicit);
    assert!((cost3 - 0.302).abs() < 1e-9, "cost3 = {cost3}");

    // 4. 显式配置 0.0 cache_read 必须保留，不得被 10% 缺省覆盖
    let explicit_zero_rule = ModelPricing {
        cache_read_price_per_million: Some(0.0),
        peak: Some(PeakPricing {
            input: 1.20,
            output: 3.00,
            cache_read: Some(0.0),
            start_minute_utc: 0,
            end_minute_utc: 720,
        }),
        long_context: Some(LongContextPricing {
            threshold: 128_000,
            input: 0.80,
            output: 5.00,
            cache_read: Some(0.0),
        }),
        ..same_input_rule.clone()
    };
    // cost = 0.2*1.20 + 0.01*5.00 + 0.1*0.0 = 0.290; savings = 0.1*(1.20 - 0.0) = 0.120
    let cost4 = table.calculate_cost(&b1, &explicit_zero_rule);
    let save4 = table.calculate_cache_savings(&b1, &explicit_zero_rule);
    assert!((cost4 - 0.290).abs() < 1e-9, "cost4 = {cost4}");
    assert!((save4 - 0.120).abs() < 1e-9, "save4 = {save4}");

    // 5. 组合档只剩一档（仅 peak 或仅 long）与全部撤档回退 base
    let only_peak = ModelPricing {
        long_context: None,
        ..same_input_rule.clone()
    };
    // peak (0.40, 3.00, 0.08): 0.2*0.40 + 0.01*3.00 + 0.1*0.08 = 0.118
    assert!((table.calculate_cost(&b1, &only_peak) - 0.118).abs() < 1e-9);

    let only_long = ModelPricing {
        peak: None,
        ..same_input_rule.clone()
    };
    // long (0.40, 5.00, 0.12): 0.2*0.40 + 0.01*5.00 + 0.1*0.12 = 0.142
    assert!((table.calculate_cost(&b1, &only_long) - 0.142).abs() < 1e-9);

    let both_removed = ModelPricing {
        peak: None,
        long_context: None,
        ..same_input_rule
    };
    // base (0.40, 1.60, 0.04): 0.2*0.40 + 0.01*1.60 + 0.1*0.04 = 0.100
    assert!((table.calculate_cost(&b1, &both_removed) - 0.100).abs() < 1e-9);
}

/// C339: 跨 UTC 午夜窗口、阈值 ±1 与分档子指纹对普通调价免疫、对分档变更敏感。
#[test]
fn cross_midnight_threshold_boundaries_and_tier_fingerprint() {
    let base_model =
        |input: f64, peak: Option<PeakPricing>, long_context: Option<LongContextPricing>| {
            CatalogModel {
                model: "custom-tier-model".to_owned(),
                display_name: "Custom Tier Model".to_owned(),
                vendor: "Test".to_owned(),
                input,
                output: 2.0,
                cache_read: Some(0.05),
                cache_write: None,
                note: "test".to_owned(),
                listed: true,
                alias_of: None,
                peak,
                long_context,
            }
        };
    let midnight_peak = PeakPricing {
        input: 1.0,
        output: 3.0,
        cache_read: None,
        start_minute_utc: 22 * 60, // 22:00 UTC
        end_minute_utc: 2 * 60,    // 02:00 UTC (跨午夜)
    };
    let long_128k = LongContextPricing {
        threshold: 128_000,
        input: 1.5,
        output: 4.0,
        cache_read: Some(0.10),
    };

    let t1 = PricingTable::with_catalog(
        &[base_model(
            0.4,
            Some(midnight_peak.clone()),
            Some(long_128k.clone()),
        )],
        HashMap::new(),
    );
    // 跨 UTC 午夜边界与阈值 ±1
    assert_eq!(
        t1.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T21:59:00Z"),
            128_000
        ),
        None
    );
    assert_eq!(
        t1.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T22:00:00Z"),
            128_000
        ),
        Some("peak")
    );
    assert_eq!(
        t1.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T01:59:00Z"),
            128_001
        ),
        Some("peak_long")
    );
    assert_eq!(
        t1.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T02:00:00Z"),
            128_001
        ),
        Some("long")
    );
    assert_eq!(
        t1.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T02:00:00Z"),
            128_000
        ),
        None
    );

    // 仅修改单价和 overrides 不改变 tier_fingerprint
    let mut peak_higher_price = midnight_peak.clone();
    peak_higher_price.input = 9.9;
    let mut long_higher_price = long_128k.clone();
    long_higher_price.output = 99.0;
    let mut overrides = HashMap::new();
    overrides.insert(
        "custom-tier-model".to_owned(),
        ModelPricingOverride {
            input_price_per_million: Some(5.0),
            ..Default::default()
        },
    );
    let t_price_only = PricingTable::with_catalog(
        &[base_model(
            2.5,
            Some(peak_higher_price),
            Some(long_higher_price),
        )],
        overrides,
    );
    assert_eq!(t1.tier_fingerprint(), t_price_only.tier_fingerprint());
    assert_ne!(t1.fingerprint(), t_price_only.fingerprint());

    // 修改阈值、窗口或撤档/重加必然改变 tier_fingerprint
    let mut long_256k = long_128k.clone();
    long_256k.threshold = 256_000;
    let t_threshold = PricingTable::with_catalog(
        &[base_model(
            0.4,
            Some(midnight_peak.clone()),
            Some(long_256k),
        )],
        HashMap::new(),
    );
    assert_ne!(t1.tier_fingerprint(), t_threshold.tier_fingerprint());

    let mut peak_shifted = midnight_peak.clone();
    peak_shifted.end_minute_utc = 3 * 60;
    let t_window = PricingTable::with_catalog(
        &[base_model(0.4, Some(peak_shifted), Some(long_128k.clone()))],
        HashMap::new(),
    );
    assert_ne!(t1.tier_fingerprint(), t_window.tier_fingerprint());

    let t_removed = PricingTable::with_catalog(&[base_model(0.4, None, None)], HashMap::new());
    assert_ne!(t1.tier_fingerprint(), t_removed.tier_fingerprint());
    assert_eq!(
        t_removed.rate_class(
            "custom-tier-model",
            utc_millis("2026-12-30T23:00:00Z"),
            300_000
        ),
        None
    );

    // 撤档后重加恢复原分档，指纹也恢复一致
    let t_readded = PricingTable::with_catalog(
        &[base_model(0.4, Some(midnight_peak), Some(long_128k))],
        HashMap::new(),
    );
    assert_eq!(t1.tier_fingerprint(), t_readded.tier_fingerprint());
}
