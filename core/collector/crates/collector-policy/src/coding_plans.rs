#![deny(unsafe_code)]

//! Coding Plan 目录校验 / 防降级、档位自动识别与模型归因纯策略 (T56, design/18 R1/R2)。
//!
//! 复用 `collector-domain::coding_plans` 的严格校验与 `updatedAt` 版本比较，
//! 经 `collector-policy-ffi` 暴露给 macOS 端，实现 Rust 与 Swift 唯一口径。

use std::collections::BTreeSet;

use collector_domain::coding_plans::{
    builtin_coding_plan_catalog_file, resolve_plan_tier as domain_resolve_plan_tier,
    AttributionMatch, CodingPlanCatalogFile, CodingPlanValidationError, VendorAttributionMatcher,
};
use collector_domain::pricing::{builtin_catalog, is_valid_updated_at, CatalogFile};
use serde_json::Value;

/// 采用远端 Coding Plan 目录与内置基线的判定结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CodingPlanCatalogDecision {
    Accept {
        updated_at: String,
        vendor_count: usize,
    },
    Reject {
        code: &'static str,
        message: String,
    },
}

/// 校验一份远端 Coding Plan 目录: JSON/schema/字段/域名红线必须合法，且 `updatedAt` 不早于内置基线。
pub fn validate_catalog(raw: &Value, builtin_updated_at: &str) -> CodingPlanCatalogDecision {
    if !is_valid_updated_at(builtin_updated_at) {
        return CodingPlanCatalogDecision::Reject {
            code: "CODING_PLANS_INVALID_BASELINE",
            message: format!("内置基线 updatedAt 无效: {builtin_updated_at}"),
        };
    }
    let bytes = match serde_json::to_vec(raw) {
        Ok(bytes) => bytes,
        Err(error) => {
            return CodingPlanCatalogDecision::Reject {
                code: "CODING_PLANS_INVALID_JSON",
                message: format!("Coding Plan 目录序列化失败: {error}"),
            }
        }
    };
    let file = match CodingPlanCatalogFile::parse_and_validate(&bytes) {
        Ok(file) => file,
        Err(error) => {
            return CodingPlanCatalogDecision::Reject {
                code: coding_plan_error_code(&error),
                message: error.to_string(),
            }
        }
    };
    if file.is_older_than(builtin_updated_at) {
        return CodingPlanCatalogDecision::Reject {
            code: "CODING_PLANS_OLDER_THAN_BUILTIN",
            message: format!(
                "远端 Coding Plan 目录 {} 早于内置基线 {builtin_updated_at}, 拒绝降级",
                file.updated_at
            ),
        };
    }
    CodingPlanCatalogDecision::Accept {
        updated_at: file.updated_at,
        vendor_count: file.vendors.len(),
    }
}

/// R2.2: 套餐档位自动识别结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedTierDecision {
    pub matched: bool,
    pub vendor_id: String,
    pub tier_id: Option<String>,
    pub tier_name: Option<String>,
    pub auto_detected: bool,
}

/// R2.2: 按目录中 `vendor_id` 与 API 返回的 `plan` 文案确定性匹配档位。
pub fn resolve_plan_tier(
    catalog: &CodingPlanCatalogFile,
    vendor_id: &str,
    raw_plan: Option<&str>,
) -> ResolvedTierDecision {
    let Some(vendor) = catalog
        .vendor(vendor_id)
        .or_else(|| catalog.vendor_for_provider(vendor_id))
    else {
        return ResolvedTierDecision {
            matched: false,
            vendor_id: vendor_id.to_owned(),
            tier_id: None,
            tier_name: None,
            auto_detected: false,
        };
    };
    match domain_resolve_plan_tier(vendor, raw_plan) {
        Some(tier) => ResolvedTierDecision {
            matched: true,
            vendor_id: vendor.id.clone(),
            tier_id: Some(tier.id.clone()),
            tier_name: Some(tier.name.clone()),
            auto_detected: true,
        },
        None => ResolvedTierDecision {
            matched: false,
            vendor_id: vendor.id.clone(),
            tier_id: None,
            tier_name: None,
            auto_detected: false,
        },
    }
}

/// R2.1: 声明式模型/Agent 归因匹配。
pub fn attribute_model(
    agent_id: Option<&str>,
    raw_model_name: &str,
    active_vendor_ids: &BTreeSet<String>,
    coding_plans: Option<&CodingPlanCatalogFile>,
    pricing_catalog: Option<&CatalogFile>,
) -> AttributionMatch {
    let plans = match coding_plans {
        Some(plans) => plans,
        None => builtin_coding_plan_catalog_file(),
    };
    let models = match pricing_catalog {
        Some(file) => file.models.as_slice(),
        None => builtin_catalog(),
    };
    let matcher = VendorAttributionMatcher::new(models, plans);
    matcher.attribute(agent_id, raw_model_name, active_vendor_ids)
}

fn coding_plan_error_code(error: &CodingPlanValidationError) -> &'static str {
    match error {
        CodingPlanValidationError::Json(_) => "CODING_PLANS_INVALID_JSON",
        CodingPlanValidationError::UnsupportedSchemaVersion(_) => {
            "CODING_PLANS_INVALID_SCHEMA_VERSION"
        }
        CodingPlanValidationError::InvalidUpdatedAt(_) => "CODING_PLANS_INVALID_UPDATED_AT",
        CodingPlanValidationError::InvalidFxRate(_) => "CODING_PLANS_INVALID_FX_RATE",
        CodingPlanValidationError::InvalidVendorCount => "CODING_PLANS_INVALID_VENDOR_COUNT",
        CodingPlanValidationError::DuplicateVendor(_) => "CODING_PLANS_DUPLICATE_VENDOR",
        CodingPlanValidationError::InvalidVendor(_) => "CODING_PLANS_INVALID_VENDOR",
        CodingPlanValidationError::ForbiddenSourceDomain(_) => "CODING_PLANS_FORBIDDEN_DOMAIN",
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use collector_domain::coding_plans::{builtin_coding_plan_updated_at, AttributionSource};
    use serde_json::json;

    #[test]
    fn parity_fixture_all_cases_pass() {
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/coding-plan-billing-parity/cases.json"
        ))
        .expect("parity fixture must be valid JSON");

        // 1. Catalog validation & anti-rollback cases
        for case in fixture["catalogValidation"].as_array().unwrap() {
            let name = case["name"].as_str().unwrap();
            let baseline = case["builtinUpdatedAt"].as_str().unwrap();
            let decision = validate_catalog(&case["catalog"], baseline);
            let expected_accepted = case["expectedAccepted"].as_bool().unwrap();
            match decision {
                CodingPlanCatalogDecision::Accept { updated_at, .. } => {
                    assert!(
                        expected_accepted,
                        "case {name}: expected reject, got accept"
                    );
                    if let Some(exp_u) = case["expectedUpdatedAt"].as_str() {
                        assert_eq!(updated_at, exp_u, "case {name}");
                    }
                }
                CodingPlanCatalogDecision::Reject { code, message } => {
                    assert!(
                        !expected_accepted,
                        "case {name}: expected accept, got reject ({code}: {message})"
                    );
                    assert_eq!(
                        code,
                        case["expectedCode"].as_str().unwrap(),
                        "case {name}: message={message}"
                    );
                }
            }
        }

        // 2. Plan tier resolution cases (including synthetic vendor!)
        let synthetic_vendor_json = &fixture["syntheticVendor"];
        let mut extended_catalog = builtin_coding_plan_catalog_file().clone();
        let synthetic_vendor =
            serde_json::from_value(synthetic_vendor_json.clone()).expect("synthetic vendor");
        extended_catalog.vendors.push(synthetic_vendor);
        extended_catalog.validate().expect("extended catalog valid");

        for case in fixture["resolvePlanTier"].as_array().unwrap() {
            let name = case["name"].as_str().unwrap();
            let vendor_id = case["vendorId"].as_str().unwrap();
            let plan = case["plan"].as_str();
            let use_extended = case["useSyntheticVendor"].as_bool().unwrap_or(false);
            let catalog = if use_extended {
                &extended_catalog
            } else {
                builtin_coding_plan_catalog_file()
            };
            let result = resolve_plan_tier(catalog, vendor_id, plan);
            let expected_tier = case["expectedTierId"].as_str();
            let expected_auto = case["expectedAutoDetected"].as_bool().unwrap();
            assert_eq!(
                result.tier_id.as_deref(),
                expected_tier,
                "resolvePlanTier case {name}"
            );
            assert_eq!(
                result.auto_detected, expected_auto,
                "resolvePlanTier autoDetected case {name}"
            );
        }

        // 3. Attribution matcher cases (including synthetic vendor & order-independence!)
        let mut reversed_catalog = extended_catalog.clone();
        reversed_catalog.vendors.reverse();

        for case in fixture["attribution"].as_array().unwrap() {
            let name = case["name"].as_str().unwrap();
            let agent = case["agentId"].as_str();
            let model = case["model"].as_str().unwrap();
            let active: BTreeSet<String> = case["activeVendorIds"]
                .as_array()
                .unwrap()
                .iter()
                .map(|v| v.as_str().unwrap().to_owned())
                .collect();
            let use_extended = case["useSyntheticVendor"].as_bool().unwrap_or(false);
            let cat = if use_extended {
                &extended_catalog
            } else {
                builtin_coding_plan_catalog_file()
            };
            let forward = attribute_model(agent, model, &active, Some(cat), None);
            let expected_vendor = case["expectedVendorId"].as_str();
            let expected_by: AttributionSource =
                serde_json::from_value(case["expectedMatchedBy"].clone()).unwrap();
            assert_eq!(
                forward.vendor_id.as_deref(),
                expected_vendor,
                "attribution case {name}"
            );
            assert_eq!(
                forward.matched_by, expected_by,
                "attribution matchedBy case {name}"
            );

            // Order-independence invariant check!
            if use_extended {
                let backward =
                    attribute_model(agent, model, &active, Some(&reversed_catalog), None);
                assert_eq!(
                    forward, backward,
                    "attribution order invariance case {name}"
                );
            }
        }
    }

    #[test]
    fn builtin_catalog_passes_self_validation() {
        let raw = serde_json::to_value(builtin_coding_plan_catalog_file()).unwrap();
        let decision = validate_catalog(&raw, builtin_coding_plan_updated_at());
        assert_eq!(
            decision,
            CodingPlanCatalogDecision::Accept {
                updated_at: builtin_coding_plan_updated_at().to_owned(),
                vendor_count: 17,
            }
        );

        let rolled_back = validate_catalog(&raw, "2099-01-01.1");
        assert!(matches!(
            rolled_back,
            CodingPlanCatalogDecision::Reject {
                code: "CODING_PLANS_OLDER_THAN_BUILTIN",
                ..
            }
        ));

        let bad_baseline = validate_catalog(&json!({}), "not-a-date");
        assert!(matches!(
            bad_baseline,
            CodingPlanCatalogDecision::Reject {
                code: "CODING_PLANS_INVALID_BASELINE",
                ..
            }
        ));
    }
}
