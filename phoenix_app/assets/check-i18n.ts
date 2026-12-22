// Checks that English and Russian use the same {placeholders} and that English has no Cyrillic.
import { DICTIONARIES } from "./src/i18n";

let bad = 0;
const ph = (s: string) =>
  [...s.matchAll(/\{(\w+)\}/g)]
    .map((m) => m[1])
    .sort()
    .join(",");
for (const [k, en] of Object.entries(DICTIONARIES.en)) {
  const ru = (DICTIONARIES.ru as Record<string, string>)[k];
  if (ru === undefined) {
    console.error("missing ru:", k);
    bad++;
    continue;
  }
  if (ph(en) !== ph(ru)) {
    console.error("placeholder mismatch:", k);
    bad++;
  }
  if (/[А-Яа-яЁё]/.test(en)) {
    console.error("cyrillic in en:", k);
    bad++;
  }
}
for (const k of Object.keys(DICTIONARIES.ru))
  if (!(k in DICTIONARIES.en)) {
    console.error("extra ru:", k);
    bad++;
  }
console.log(
  bad === 0
    ? `i18n ok: ${Object.keys(DICTIONARIES.en).length} keys`
    : `${bad} problems`,
);
process.exit(bad === 0 ? 0 : 1);
