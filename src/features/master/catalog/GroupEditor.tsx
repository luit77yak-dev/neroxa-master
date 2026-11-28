import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";

type Row = Record<string, unknown>;
export type GroupSnapshot = { groups: Row[]; addons: Row[]; links: Row[] };
type Addon = {
  key: string;
  id: string | null;
  name: string;
  price: string;
  active: boolean;
};
type Draft = {
  id: string | null;
  name: string;
  required: boolean;
  min: string;
  max: string;
  active: boolean;
  order: string;
  addons: Addon[];
  products: string[];
};

function emptyDraft(): Draft {
  return {
    id: null,
    name: "",
    required: false,
    min: "0",
    max: "1",
    active: true,
    order: "0",
    addons: [],
    products: [],
  };
}

export function GroupEditor({
  snapshot,
  products,
  disabled,
  onSave,
}: {
  snapshot: GroupSnapshot;
  products: { id: string; name: string; active: boolean }[];
  disabled: boolean;
  onSave: (id: string | null, fields: Row) => Promise<void>;
}) {
  const [draft, setDraft] = useState<Draft | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const blocked = disabled || busy;
  const open = (group?: Row) => {
    if (blocked) return;
    setError(null);
    if (!group) {
      setDraft(emptyDraft());
      return;
    }
    const id = String(group.id);
    setDraft({
      id,
      name: String(group.name),
      required: group.required === true,
      min: String(group.min_selections),
      max: String(group.max_selections),
      active: group.active === true,
      order: String(group.sort_order),
      addons: snapshot.addons
        .filter((a) => a.group_id === id)
        .map((a) => ({
          key: String(a.id),
          id: String(a.id),
          name: String(a.name),
          price: String(a.price_delta),
          active: a.active === true,
        })),
      products: snapshot.links.filter((l) => l.group_id === id).map((l) => String(l.product_id)),
    });
  };
  const patch = (fields: Partial<Draft>) => {
    setError(null);
    setDraft((d) => (d ? { ...d, ...fields } : d));
  };
  const patchAddon = (key: string, fields: Partial<Addon>) => {
    setDraft((d) =>
      d ? { ...d, addons: d.addons.map((a) => (a.key === key ? { ...a, ...fields } : a)) } : d,
    );
  };
  const save = async () => {
    if (!draft || blocked || lock.current) return;
    setError(null);
    const min = Number(draft.min);
    const max = Number(draft.max);
    const order = Number(draft.order);
    const requiredMin = Math.max(min, draft.required ? 1 : 0);
    if (
      !draft.name.trim() ||
      !/^\d+$/.test(draft.min) ||
      !/^\d+$/.test(draft.max) ||
      !/^\d+$/.test(draft.order) ||
      order > 9999999 ||
      max < Math.max(1, requiredMin) ||
      max > 50 ||
      (!draft.active && draft.products.length > 0) ||
      (draft.products.length > 0 && draft.addons.filter((a) => a.active).length < requiredMin) ||
      draft.addons.some((a) => !a.name.trim() || !/^\d+(\.\d{1,2})?$/.test(a.price))
    ) {
      setError("Revise os nomes, preços, limites e produtos vinculados.");
      return;
    }
    lock.current = true;
    setBusy(true);
    try {
      await onSave(draft.id, {
        name: draft.name.trim(),
        required: draft.required,
        min_selections: min,
        max_selections: max,
        active: draft.active,
        sort_order: order,
        addons: draft.addons.map((a, index) => ({
          id: a.id,
          name: a.name.trim(),
          price_delta: Number(a.price),
          active: a.active,
          sort_order: index,
        })),
        product_ids: draft.products,
      });
      setDraft(null);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Grupo não confirmado.");
    } finally {
      setBusy(false);
      lock.current = false;
    }
  };
  return (
    <Card className="space-y-4 p-4 sm:p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-semibold">Grupos de personalização</h2>
          <p className="text-sm text-muted-foreground">
            Configure opções, preços e limites para os produtos desta loja.
          </p>
        </div>
        <Button type="button" disabled={blocked} onClick={() => open()}>
          Novo grupo
        </Button>
      </div>
      <div className="grid gap-2 sm:grid-cols-2">
        {snapshot.groups.map((g) => (
          <button
            key={String(g.id)}
            type="button"
            disabled={blocked}
            onClick={() => open(g)}
            className="rounded-xl border p-3 text-left disabled:opacity-50"
          >
            <strong>{String(g.name)}</strong>
            <p className="text-xs text-muted-foreground">
              {g.active === true ? "Ativo" : "Inativo"} · {String(g.min_selections)}–
              {String(g.max_selections)} opções
            </p>
          </button>
        ))}
      </div>
      {draft && (
        <fieldset disabled={blocked} className="space-y-4 rounded-xl border p-4">
          <legend className="font-semibold">{draft.id ? "Editar grupo" : "Novo grupo"}</legend>
          <label className="block text-sm">
            Nome
            <input
              className="mt-1 w-full rounded-lg border bg-background p-2"
              value={draft.name}
              maxLength={200}
              onChange={(e) => patch({ name: e.target.value })}
            />
          </label>
          <div className="grid grid-cols-3 gap-2">
            {(["min", "max", "order"] as const).map((key) => (
              <label key={key} className="text-sm">
                {key === "min" ? "Mínimo" : key === "max" ? "Máximo" : "Ordem"}
                <input
                  type="number"
                  min={0}
                  step={1}
                  className="mt-1 w-full rounded-lg border bg-background p-2"
                  value={draft[key]}
                  onChange={(e) => patch({ [key]: e.target.value })}
                />
              </label>
            ))}
          </div>
          <label className="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              checked={draft.required}
              onChange={(e) => patch({ required: e.target.checked })}
            />
            Seleção obrigatória
          </label>
          <label className="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              checked={draft.active}
              onChange={(e) => patch({ active: e.target.checked })}
            />
            Grupo ativo
          </label>
          <h3 className="font-semibold">Opções e preços adicionais</h3>
          {draft.addons.map((addon) => (
            <div key={addon.key} className="grid gap-2 rounded-lg border p-3 sm:grid-cols-3">
              <label className="text-sm">
                Nome
                <input
                  className="w-full rounded border bg-background p-2"
                  value={addon.name}
                  onChange={(e) => patchAddon(addon.key, { name: e.target.value })}
                />
              </label>
              <label className="text-sm">
                Preço (R$)
                <input
                  type="number"
                  min="0"
                  step="0.01"
                  className="w-full rounded border bg-background p-2"
                  value={addon.price}
                  onChange={(e) => patchAddon(addon.key, { price: e.target.value })}
                />
              </label>
              <label className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={addon.active}
                  onChange={(e) => patchAddon(addon.key, { active: e.target.checked })}
                />
                Disponível
              </label>
            </div>
          ))}
          <Button
            type="button"
            variant="outline"
            disabled={draft.addons.length >= 100}
            onClick={() =>
              patch({
                addons: [
                  ...draft.addons,
                  { key: crypto.randomUUID(), id: null, name: "", price: "0", active: true },
                ],
              })
            }
          >
            Adicionar opção
          </Button>
          <h3 className="font-semibold">Produtos vinculados</h3>
          <div className="max-h-60 space-y-2 overflow-auto rounded-lg border p-3">
            {products.map((p) => (
              <label key={p.id} className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={draft.products.includes(p.id)}
                  onChange={(e) =>
                    patch({
                      products: e.target.checked
                        ? [...draft.products, p.id]
                        : draft.products.filter((id) => id !== p.id),
                    })
                  }
                />
                {p.name}
                {!p.active && " (inativo)"}
              </label>
            ))}
          </div>
          {!draft.active && draft.products.length > 0 && (
            <p className="text-sm text-muted-foreground">
              Remova os vínculos para desativar o grupo.
            </p>
          )}
          {error && (
            <p role="alert" className="text-sm text-destructive">
              {error}
            </p>
          )}
          <div className="flex flex-wrap gap-2">
            <Button type="button" onClick={() => void save()}>
              {busy ? "Salvando..." : "Salvar grupo e vínculos"}
            </Button>
            <Button type="button" variant="outline" onClick={() => setDraft(null)}>
              Cancelar
            </Button>
          </div>
        </fieldset>
      )}
    </Card>
  );
}
