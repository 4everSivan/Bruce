//! Cloudflare Trace 出口探测的共享纯规则 (C269, design/11)。
//!
//! mac 设置页、Windows 设置页与采集引擎此前各持一份国家码表与 Trace 解析 /
//! IP 脱敏实现; 这里保留唯一实现, 网络与代理差异仍留在各端。

use std::net::IpAddr;

pub const PRIMARY_TRACE_URL: &str = "https://cloudflare.com/cdn-cgi/trace";
pub const FALLBACK_TRACE_URL: &str = "https://1.1.1.1/cdn-cgi/trace";

/// 脱敏后的出口信息。
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Trace {
    pub country: String,
    pub masked_ip: String,
}

/// ISO 3166-1 alpha-2 (249 个正式分配项); 拒绝 Trace 的未知及 CLDR 宏地区码。
pub fn is_country_code(code: &str) -> bool {
    const COUNTRIES: &str = "AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ \
        BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ \
        CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ \
        DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR \
        GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY \
        HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP \
        KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY \
        MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ \
        NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY \
        QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ \
        TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ \
        VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW";
    COUNTRIES
        .split_ascii_whitespace()
        .any(|country| country == code)
}

/// 解析 `cloudflare.com/cdn-cgi/trace` 响应; 字段缺失 / 重复 / 非法国家码或 IP 返回 None。
pub fn parse_trace(body: &[u8]) -> Option<Trace> {
    let content = std::str::from_utf8(body).ok()?;
    let mut country = None;
    let mut ip = None;
    for line in content.lines() {
        if let Some(value) = line.strip_prefix("loc=") {
            if country.replace(value).is_some() {
                return None;
            }
        }
        if let Some(value) = line.strip_prefix("ip=") {
            if ip.replace(value).is_some() {
                return None;
            }
        }
    }
    let country = country?;
    if !is_country_code(country) {
        return None;
    }
    let address = ip?.parse::<IpAddr>().ok()?;
    Some(Trace {
        country: country.to_owned(),
        masked_ip: mask_ip(address),
    })
}

fn mask_ip(address: IpAddr) -> String {
    match address {
        IpAddr::V4(address) => {
            let octets = address.octets();
            format!("{}.{}.***.***", octets[0], octets[1])
        }
        IpAddr::V6(address) => {
            let parts = address.segments();
            format!(
                "{:x}:{:x}:****:****:****:****:****:****",
                parts[0], parts[1]
            )
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_and_masks_ipv4_trace() {
        let trace = parse_trace(b"fl=1\nip=203.0.113.42\nloc=JP\ntls=TLSv1.3\n").unwrap();
        assert_eq!(trace.country, "JP");
        assert_eq!(trace.masked_ip, "203.0.***.***");
    }

    #[test]
    fn rejects_unknown_country_and_duplicate_fields() {
        assert!(parse_trace(b"ip=203.0.113.42\nloc=XX\n").is_none());
        assert!(parse_trace(b"ip=203.0.113.42\nip=203.0.113.43\nloc=JP\n").is_none());
        assert!(parse_trace(b"loc=JP\n").is_none());
    }
}
