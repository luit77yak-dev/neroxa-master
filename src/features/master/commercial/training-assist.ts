// Training-only adapter of the deterministic Food Assist grammar.
// Exercise menu, no external API, personal data persistence or production order.
export type TrainingProduct = "calabresa" | "frango" | "meio-a-meio";
export type TrainingItem = { product: TrainingProduct; quantity: number };

export const trainingProducts = {
  calabresa: { name: "Pizza de calabresa", cents: 4000 },
  frango: { name: "Pizza de frango", cents: 4200 },
  "meio-a-meio": { name: "Pizza meio a meio", cents: 4200 },
} as const;

const counts: Record<string, number> = {
  um: 1,
  uma: 1,
  dois: 2,
  duas: 2,
  tres: 3,
  quatro: 4,
  cinco: 5,
  seis: 6,
  sete: 7,
  oito: 8,
  nove: 9,
  dez: 10,
};
const normalize = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[-–—]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/\bpizzas\b/g, "pizza");

function parseItem(raw: string): TrainingItem | null {
  let s = normalize(raw);
  let quantity = 1;
  const q = s.match(
    /^(\d+|um|uma|dois|duas|tres|quatro|cinco|seis|sete|oito|nove|dez)\s+(?:x\s+)?(.+)$/,
  );
  if (q) {
    quantity = counts[q[1]] ?? Number(q[1]);
    s = q[2];
  }
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10) return null;
  s = s.replace(/\s+(?:tamanho\s+)?(?:grande|g)$/, "");
  s = s.replace(/^pizza\s+(?:de\s+)?/, "");
  if (s === "calabresa" || s === "frango") return { product: s, quantity };
  if (
    s === "meio a meio" ||
    /^mei[ao]\s+(?:de\s+)?calabresa\s+(?:e\s+)?mei[ao]\s+(?:de\s+)?frango$/.test(s) ||
    /^mei[ao]\s+(?:de\s+)?frango\s+(?:e\s+)?mei[ao]\s+(?:de\s+)?calabresa$/.test(s)
  ) {
    return { product: "meio-a-meio", quantity };
  }
  return null;
}

export function parseTrainingAssist(text: string): TrainingItem[] | null {
  if (!text.trim() || text.length > 500) return null;
  let attempts = 0;
  function segment(s: string, depth = 0): TrainingItem[] | null {
    if (++attempts > 200 || depth > 10) return null;
    const line = parseItem(s);
    if (line) return [line];
    for (const match of s.matchAll(/\s+e\s+/gi)) {
      const i = match.index ?? 0;
      const left = segment(s.slice(0, i), depth + 1);
      if (!left) continue;
      const right = segment(s.slice(i + match[0].length), depth + 1);
      if (right) return [...left, ...right];
    }
    return null;
  }
  const items: TrainingItem[] = [];
  for (const clause of text.trim().split(/[,;\n]+/)) {
    if (!clause.trim()) continue;
    const parsed = segment(clause);
    if (!parsed) return null;
    items.push(...parsed);
  }
  return items.length >= 1 && items.length <= 20 ? items : null;
}
