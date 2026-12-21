//! Generador de contraseñas y frases, y estimación de fortaleza: los mismos criterios que Hush para Mac.

use serde::{Deserialize, Serialize};

const UPPER: &str = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
const LOWER: &str = "abcdefghijklmnopqrstuvwxyz";
const DIGITS: &str = "0123456789";
const SYMBOLS: &str = "!@#$%^&*()-_=+[]{};:,.?/~";
const AMBIGUOUS: &str = "Il1O0o|`'\"";

const SPANISH_WORDS: &str = include_str!("words/es.txt");
const ENGLISH_WORDS: &str = include_str!("words/en.txt");

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct GeneratorOptions {
    pub length: usize,
    pub uppercase: bool,
    pub lowercase: bool,
    pub digits: bool,
    pub symbols: bool,
    pub avoid_ambiguous: bool,
    pub require_each_group: bool,
    pub use_passphrase: bool,
    pub word_count: usize,
    pub separator: String,
    pub capitalize: bool,
    pub add_number: bool,
    /// Idioma de las palabras de la frase ("es" o cualquier otro, que usa la lista inglesa).
    pub language: String,
}

impl Default for GeneratorOptions {
    fn default() -> Self {
        GeneratorOptions {
            length: 24,
            uppercase: true,
            lowercase: true,
            digits: true,
            symbols: true,
            avoid_ambiguous: true,
            require_each_group: true,
            use_passphrase: false,
            word_count: 5,
            separator: "-".into(),
            capitalize: true,
            add_number: true,
            language: "es".into(),
        }
    }
}

/// Número uniforme en 0..upper sin sesgo (muestreo con rechazo), con el generador del sistema.
pub fn uniform(upper: usize) -> usize {
    assert!(upper > 0 && upper <= u32::MAX as usize);
    let bound = upper as u32;
    let limit = u32::MAX - u32::MAX % bound;
    loop {
        let mut bytes = [0u8; 4];
        getrandom::fill(&mut bytes).expect("sin generador aleatorio del sistema");
        let value = u32::from_le_bytes(bytes);
        if value < limit {
            return (value % bound) as usize;
        }
    }
}

fn groups(o: &GeneratorOptions) -> Vec<Vec<char>> {
    let mut result: Vec<Vec<char>> = Vec::new();
    if o.uppercase { result.push(UPPER.chars().collect()); }
    if o.lowercase { result.push(LOWER.chars().collect()); }
    if o.digits { result.push(DIGITS.chars().collect()); }
    if o.symbols { result.push(SYMBOLS.chars().collect()); }
    if result.is_empty() { result.push(LOWER.chars().collect()); }
    if o.avoid_ambiguous {
        result = result.into_iter().map(|g| g.into_iter().filter(|c| !AMBIGUOUS.contains(*c)).collect()).collect();
    }
    result
}

fn words(language: &str) -> Vec<&'static str> {
    let list = if language.starts_with("es") { SPANISH_WORDS } else { ENGLISH_WORDS };
    list.lines().filter(|w| !w.is_empty()).collect()
}

pub fn generate(o: &GeneratorOptions) -> String {
    if o.use_passphrase {
        let list = words(&o.language);
        let mut parts: Vec<String> = (0..o.word_count.max(2)).map(|_| list[uniform(list.len())].to_string()).collect();
        if o.capitalize {
            parts = parts
                .into_iter()
                .map(|w| {
                    let mut chars = w.chars();
                    chars.next().map(|f| f.to_uppercase().collect::<String>() + chars.as_str()).unwrap_or_default()
                })
                .collect();
        }
        if o.add_number {
            parts.push(uniform(100).to_string());
        }
        return parts.join(&o.separator);
    }
    let sets = groups(o);
    let pool: Vec<char> = sets.iter().flatten().copied().collect();
    let length = o.length.clamp(4, 128).max(if o.require_each_group { sets.len() } else { 1 });
    let mut chars: Vec<char> = Vec::with_capacity(length);
    if o.require_each_group {
        for set in &sets {
            chars.push(set[uniform(set.len())]);
        }
    }
    while chars.len() < length {
        chars.push(pool[uniform(pool.len())]);
    }
    // Fisher-Yates para que los obligatorios no queden al principio.
    for i in (1..chars.len()).rev() {
        chars.swap(i, uniform(i + 1));
    }
    chars.into_iter().collect()
}

pub fn entropy(o: &GeneratorOptions) -> f64 {
    if o.use_passphrase {
        let count = words(&o.language).len() as f64;
        return o.word_count.max(2) as f64 * count.log2() + if o.add_number { 100f64.log2() } else { 0.0 };
    }
    let pool: usize = groups(o).iter().map(Vec::len).sum();
    o.length.clamp(4, 128) as f64 * (pool.max(2) as f64).log2()
}

pub struct Strength {
    pub bits: f64,
    pub fraction: f64,
    pub label: &'static str,
}

pub fn strength_of_bits(bits: f64) -> Strength {
    let (rank, label) = if bits < 28.0 {
        (0, "Muy débil")
    } else if bits < 45.0 {
        (1, "Débil")
    } else if bits < 64.0 {
        (2, "Aceptable")
    } else if bits < 100.0 {
        (3, "Fuerte")
    } else {
        (4, "Muy fuerte")
    };
    Strength { bits, fraction: (rank + 1) as f64 / 5.0, label }
}

/// Estimación sencilla para contraseñas que no hemos generado nosotros (la misma que en Mac).
pub fn strength(password: &str) -> Strength {
    if password.is_empty() {
        return strength_of_bits(0.0);
    }
    let mut pool = 0;
    if password.chars().any(char::is_lowercase) { pool += 26; }
    if password.chars().any(char::is_uppercase) { pool += 26; }
    if password.chars().any(char::is_numeric) { pool += 10; }
    if password.chars().any(|c| !c.is_alphabetic() && !c.is_numeric()) { pool += 33; }
    let count = password.chars().count();
    let unique = password.chars().collect::<std::collections::HashSet<_>>().len();
    // Penaliza repeticiones: cuenta caracteres únicos más la mitad del resto.
    let effective = unique as f64 + (count - unique) as f64 * 0.5;
    strength_of_bits(effective * (pool.max(2) as f64).log2())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_requested_length_with_every_group() {
        let o = GeneratorOptions::default();
        for _ in 0..200 {
            let p = generate(&o);
            assert_eq!(p.chars().count(), 24);
            assert!(p.chars().any(char::is_uppercase));
            assert!(p.chars().any(char::is_lowercase));
            assert!(p.chars().any(|c| c.is_ascii_digit()));
            assert!(p.chars().any(|c| SYMBOLS.contains(c)));
            assert!(!p.chars().any(|c| AMBIGUOUS.contains(c)));
        }
    }

    #[test]
    fn passphrase_uses_word_lists() {
        let o = GeneratorOptions { use_passphrase: true, ..Default::default() };
        let p = generate(&o);
        assert_eq!(p.split('-').count(), 6);
        assert_eq!(words("es").len(), 8192);
        assert_eq!(words("en").len(), 7776);
        assert!((entropy(&o) - (5.0 * 13.0 + 100f64.log2())).abs() < 0.01);
    }

    #[test]
    fn strength_matches_mac() {
        assert_eq!(strength("1234").label, "Muy débil");
        assert_eq!(strength("abcdefgh").label, "Débil");
        assert_eq!(strength("Abcdefgh12").label, "Aceptable");
        assert_eq!(strength("Gq7#pL2!vX9@mR4$kT8&").label, "Muy fuerte");
    }
}
