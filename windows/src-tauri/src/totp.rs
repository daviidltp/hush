//! Códigos 2FA (TOTP) en los formatos de KeePassXC/KeePassium (`otp`), KeePass 2 (`TimeOtp-*`)
//! y el antiguo (`TOTP Seed`), como Hush para Mac.

use hmac::{Hmac, KeyInit, Mac};

macro_rules! hmac_with {
    ($digest:ty, $key:expr, $message:expr) => {{
        let mut mac = <Hmac<$digest> as KeyInit>::new_from_slice($key).expect("HMAC acepta claves de cualquier tamaño");
        mac.update($message);
        mac.finalize().into_bytes().to_vec()
    }};
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Algorithm {
    Sha1,
    Sha256,
    Sha512,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Totp {
    pub secret: Vec<u8>,
    pub digits: u32,
    pub period: u64,
    pub algorithm: Algorithm,
}

fn algorithm(name: &str) -> Algorithm {
    match name.replace("HMAC-", "").to_uppercase().as_str() {
        "SHA256" => Algorithm::Sha256,
        "SHA512" => Algorithm::Sha512,
        _ => Algorithm::Sha1,
    }
}

impl Totp {
    pub const FIELD_KEYS: [&'static str; 7] =
        ["otp", "TOTP Seed", "TOTP Settings", "TimeOtp-Secret-Base32", "TimeOtp-Length", "TimeOtp-Period", "TimeOtp-Algorithm"];

    pub fn from_entry(entry: &keepass::db::Entry) -> Option<Totp> {
        let get = |k: &str| entry.get(k).unwrap_or("").to_string();
        let otp = get("otp");
        if !otp.is_empty() {
            return Totp::parse(&otp);
        }
        let kp2 = get("TimeOtp-Secret-Base32");
        if !kp2.is_empty() {
            return Some(Totp {
                secret: base32_decode(&kp2)?,
                digits: get("TimeOtp-Length").parse().unwrap_or(6),
                period: get("TimeOtp-Period").parse().unwrap_or(30),
                algorithm: algorithm(&get("TimeOtp-Algorithm")),
            });
        }
        let seed = get("TOTP Seed");
        if !seed.is_empty() {
            let settings = get("TOTP Settings");
            let mut parts = settings.split(';');
            let period = parts.next().and_then(|p| p.parse().ok()).unwrap_or(30);
            let digits = parts.next().and_then(|p| p.parse().ok()).unwrap_or(6);
            return Some(Totp { secret: base32_decode(&seed)?, digits, period, algorithm: Algorithm::Sha1 });
        }
        None
    }

    /// Lo que se enseña en el editor: el enlace `otpauth://` o la clave tal y como está guardada.
    pub fn raw_value(entry: &keepass::db::Entry) -> String {
        for key in ["otp", "TimeOtp-Secret-Base32", "TOTP Seed"] {
            if let Some(v) = entry.get(key).filter(|v| !v.is_empty()) {
                return v.to_string();
            }
        }
        String::new()
    }

    /// Acepta un enlace `otpauth://totp/...` o directamente la clave en base32.
    pub fn parse(text: &str) -> Option<Totp> {
        let trimmed = text.trim();
        if !trimmed.to_lowercase().starts_with("otpauth://") {
            return base32_decode(trimmed).map(|secret| Totp { secret, digits: 6, period: 30, algorithm: Algorithm::Sha1 });
        }
        let parsed = url::Url::parse(trimmed).ok()?;
        if !parsed.host_str()?.eq_ignore_ascii_case("totp") {
            return None;
        }
        let mut secret = None;
        let (mut digits, mut period, mut algo) = (6u32, 30u64, Algorithm::Sha1);
        for (name, value) in parsed.query_pairs() {
            match name.to_lowercase().as_str() {
                "secret" => secret = base32_decode(&value),
                "digits" => digits = value.parse().unwrap_or(6),
                "period" => period = value.parse().unwrap_or(30),
                "algorithm" => algo = algorithm(&value),
                _ => {}
            }
        }
        if !(6..=10).contains(&digits) || period == 0 {
            return None;
        }
        Some(Totp { secret: secret?, digits, period, algorithm: algo })
    }

    pub fn code_at(&self, unix_seconds: u64) -> String {
        let counter = (unix_seconds / self.period).to_be_bytes();
        let mac: Vec<u8> = match self.algorithm {
            Algorithm::Sha1 => hmac_with!(sha1::Sha1, &self.secret, &counter),
            Algorithm::Sha256 => hmac_with!(sha2::Sha256, &self.secret, &counter),
            Algorithm::Sha512 => hmac_with!(sha2::Sha512, &self.secret, &counter),
        };
        let offset = (mac[mac.len() - 1] & 0x0f) as usize;
        let value = ((mac[offset] as u32 & 0x7f) << 24)
            | ((mac[offset + 1] as u32) << 16)
            | ((mac[offset + 2] as u32) << 8)
            | mac[offset + 3] as u32;
        let modulus = 10u64.pow(self.digits);
        format!("{:0width$}", value as u64 % modulus, width = self.digits as usize)
    }

    pub fn remaining_at(&self, unix_seconds: u64) -> u64 {
        self.period - unix_seconds % self.period
    }
}

pub fn base32_decode(text: &str) -> Option<Vec<u8>> {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    let clean: Vec<u8> = text.to_uppercase().bytes().filter(|c| !matches!(c, b'=' | b' ' | b'-')).collect();
    if clean.is_empty() {
        return None;
    }
    let (mut buffer, mut bits, mut out) = (0u64, 0u32, Vec::new());
    for c in clean {
        let index = ALPHABET.iter().position(|a| *a == c)? as u64;
        buffer = (buffer << 5) | index;
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xff) as u8);
        }
    }
    (!out.is_empty()).then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    // Vectores del RFC 6238 (secreto "12345678901234567890").
    #[test]
    fn rfc6238_vectors() {
        let sha1 = Totp { secret: b"12345678901234567890".to_vec(), digits: 8, period: 30, algorithm: Algorithm::Sha1 };
        assert_eq!(sha1.code_at(59), "94287082");
        assert_eq!(sha1.code_at(1111111109), "07081804");
        let sha256 = Totp { secret: b"12345678901234567890123456789012".to_vec(), digits: 8, period: 30, algorithm: Algorithm::Sha256 };
        assert_eq!(sha256.code_at(59), "46119246");
        let sha512 = Totp {
            secret: b"1234567890123456789012345678901234567890123456789012345678901234".to_vec(),
            digits: 8,
            period: 30,
            algorithm: Algorithm::Sha512,
        };
        assert_eq!(sha512.code_at(59), "90693936");
    }

    #[test]
    fn parses_otpauth_and_bare_keys() {
        let t = Totp::parse("otpauth://totp/Hush:david?secret=JBSWY3DPEHPK3PXP&digits=8&period=60&algorithm=SHA256").unwrap();
        assert_eq!((t.digits, t.period, t.algorithm), (8, 60, Algorithm::Sha256));
        assert_eq!(Totp::parse("jbsw y3dp ehpk 3pxp").unwrap().secret, base32_decode("JBSWY3DPEHPK3PXP").unwrap());
        assert!(Totp::parse("otpauth://hotp/x?secret=JBSWY3DPEHPK3PXP").is_none());
    }
}
