// Textos: la interfaz está escrita en español y se traduce con los mismos archivos que Hush para Mac
// (Resources/i18n), más src/i18n/<idioma>.json para lo que solo existe en Windows.
import macDe from "../../../Resources/i18n/de.json";
import macEn from "../../../Resources/i18n/en.json";
import macFr from "../../../Resources/i18n/fr.json";
import macIt from "../../../Resources/i18n/it.json";
import macPt from "../../../Resources/i18n/pt-BR.json";
import winDe from "../i18n/de.json";
import winEn from "../i18n/en.json";
import winFr from "../i18n/fr.json";
import winIt from "../i18n/it.json";
import winPt from "../i18n/pt-BR.json";

type Table = Record<string, string>;

const tables: Record<string, Table> = {
  en: { ...macEn, ...winEn },
  de: { ...macDe, ...winDe },
  fr: { ...macFr, ...winFr },
  it: { ...macIt, ...winIt },
  "pt-BR": { ...macPt, ...winPt },
};

let table: Table = {};
export let locale = "es";

/** Elige el idioma de Windows (como Hush para Mac sigue el del Mac). */
export function setLanguage(language: string) {
  const lang = language.toLowerCase();
  if (lang.startsWith("es")) {
    locale = "es";
    table = {};
  } else if (lang.startsWith("pt")) {
    locale = "pt-BR";
    table = tables["pt-BR"] ?? {};
  } else {
    const short = lang.slice(0, 2);
    locale = tables[short] ? short : "en";
    table = tables[locale] ?? {};
  }
  document.documentElement.lang = locale;
}

/** Traduce y rellena los huecos %@ / %lld en orden. */
export function t(text: string, ...args: (string | number)[]): string {
  let out = table[text] ?? text;
  let i = 0;
  out = out.replace(/%(\d+\$)?(@|lld|d)/g, (_, position: string | undefined) => {
    const index = position ? Number.parseInt(position, 10) - 1 : i++;
    return String(args[index] ?? "");
  });
  return out.replace(/%%/g, "%");
}

export function relative(iso: string | null): string {
  if (!iso) return "";
  const date = new Date(iso);
  const seconds = (date.getTime() - Date.now()) / 1000;
  if (Math.abs(seconds) < 60) return t("ahora");
  const format = new Intl.RelativeTimeFormat(locale, { numeric: "auto", style: "short" });
  const units: [Intl.RelativeTimeFormatUnit, number][] = [
    ["year", 31536000],
    ["month", 2592000],
    ["week", 604800],
    ["day", 86400],
    ["hour", 3600],
    ["minute", 60],
  ];
  for (const [unit, size] of units) {
    if (Math.abs(seconds) >= size) return format.format(Math.round(seconds / size), unit);
  }
  return t("ahora");
}

export function longDate(iso: string | null): string {
  if (!iso) return "—";
  return new Intl.DateTimeFormat(locale, { dateStyle: "long", timeStyle: "short" }).format(new Date(iso));
}

export function fileSize(bytes: number): string {
  const format = new Intl.NumberFormat(locale, { maximumFractionDigits: 1 });
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${format.format(bytes / 1024)} KB`;
  return `${format.format(bytes / 1024 / 1024)} MB`;
}
