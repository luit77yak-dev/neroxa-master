import { useEffect, useMemo, useRef, useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import {
  Check,
  ChevronDown,
  Edit3,
  Image as ImageIcon,
  Loader2,
  Plus,
  Save,
  Trash2,
  X,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { MasterShell } from "@/features/master/shell/MasterShell";
import { canPerform } from "@/features/master/permissions";
import type { NeroxaPlatformRole } from "@/features/master/clients/services";
import { commercialCatalogRequest } from "@/features/master/catalog/commercial-transport";
import { GroupEditor, type GroupSnapshot } from "@/features/master/catalog/GroupEditor";

export const Route = createFileRoute("/master-catalogo")({ component: MasterCatalogo });

type Instance = {
  id: string;
  name: string;
  slug: string;
  status: string;
  organization_id: string;
};

type Category = {
  id: string;
  instance_id: string;
  name: string;
  slug: string;
  description: string | null;
  image_url: string | null;
  sort_order: number;
  active: boolean;
};

type Product = {
  id: string;
  instance_id: string;
  category_id: string | null;
  name: string;
  slug: string;
  description: string | null;
  image_url: string | null;
  price: number | null;
  active: boolean;
  sort_order: number;
  metadata: Record<string, unknown>;
};

type ProductForm = {
  name: string;
  slug: string;
  categoryId: string;
  description: string;
  imageUrl: string;
  price: string;
  sortOrder: string;
  active: boolean;
  kind: "PIZZA" | "SIMPLE" | "BURGER" | "SIDE" | "DRINK" | "COMBO";
  featured: boolean;
  available: boolean;
  allowHalf: boolean;
};

const STOREFRONT_THEMES = [
  {
    id: "neroxa-classic",
    label: "Neroxa Classic",
    description: "Visual clássico para cardápios de alimentação.",
  },
  {
    id: "neroxa-horizontal",
    label: "Neroxa Horizontal",
    description: "Cardápio com navegação e cards horizontais.",
  },
  {
    id: "neroxa-accordion",
    label: "Neroxa Accordion",
    description: "Categorias organizadas em blocos expansíveis.",
  },
  {
    id: "burger-club",
    label: "Burger Club",
    description: "Visual alternativo para hamburguerias e operações similares.",
  },
] as const;

const emptyProduct: ProductForm = {
  name: "",
  slug: "",
  categoryId: "",
  description: "",
  imageUrl: "",
  price: "0",
  sortOrder: "0",
  active: true,
  kind: "SIMPLE",
  featured: false,
  available: true,
  allowHalf: false,
};

function slugify(value: string) {
  return value
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/(^-|-$)/g, "");
}

function money(value: number | null | undefined) {
  if (value == null || !Number.isFinite(Number(value))) return "—";
  return Number(value).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

function MasterCatalogo() {
  const [role, setRole] = useState<NeroxaPlatformRole | null>(null);
  const [instances, setInstances] = useState<Instance[]>([]);
  const [instanceId, setInstanceId] = useState("");
  const [categories, setCategories] = useState<Category[]>([]);
  const [products, setProducts] = useState<Product[]>([]);
  const [groupSnapshot, setGroupSnapshot] = useState<GroupSnapshot | null>(null);
  const groupSaving = useRef(false);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [categoryName, setCategoryName] = useState("");
  const [categorySlug, setCategorySlug] = useState("");
  const [categoryDescription, setCategoryDescription] = useState("");
  const [categoryImage, setCategoryImage] = useState("");
  const [categoryOrder, setCategoryOrder] = useState("0");
  const [categoryActive, setCategoryActive] = useState(true);
  const [editingCategory, setEditingCategory] = useState<string | null>(null);
  const [productForm, setProductForm] = useState<ProductForm>(emptyProduct);
  const [editingProduct, setEditingProduct] = useState<string | null>(null);
  const [expandedCategory, setExpandedCategory] = useState<string | null>(null);
  const [storefrontTheme, setStorefrontTheme] = useState("neroxa-classic");
  const [savingTheme, setSavingTheme] = useState(false);
  const catalogRequest = useRef(0);
  const loadedCatalog = useRef<string | null>(null);

  const loadInstances = async () => {
    const result = await commercialCatalogRequest("instances", {});
    const next = result.instances as Instance[];
    setInstances(next.filter((item) => item.status !== "ARCHIVED"));
    if (!instanceId && next.length)
      setInstanceId(next.find((item) => item.status === "ACTIVE")?.id ?? next[0].id);
    if (!next.length) setLoading(false);
  };

  const loadCatalog = async (id: string) => {
    if (!id) return;
    const request = ++catalogRequest.current;
    loadedCatalog.current = null;
    setCategories([]);
    setProducts([]);
    setGroupSnapshot(null);
    setLoading(true);
    setError(null);
    try {
      const result = await commercialCatalogRequest("read", { instance_id: id });
      if (request !== catalogRequest.current) return;
      const theme = result.storefront_theme;
      setStorefrontTheme(STOREFRONT_THEMES.some((t) => t.id === theme) ? theme! : "neroxa-classic");
      setCategories(result.categories as Category[]);
      setProducts(result.products as Product[]);
      setGroupSnapshot({
        groups: result.addon_groups,
        addons: result.addons,
        links: result.product_addon_groups,
      });
      loadedCatalog.current = id;
    } catch (cause) {
      if (request === catalogRequest.current)
        setError(cause instanceof Error ? cause.message : "Não foi possível carregar o catálogo.");
    } finally {
      if (request === catalogRequest.current) setLoading(false);
    }
  };

  useEffect(() => {
    void commercialCatalogRequest("access", {})
      .then((access) => setRole(access.active ? access.role : null))
      .catch(() => setRole(null));
    void loadInstances().catch((cause) => {
      setError(cause instanceof Error ? cause.message : "Não foi possível carregar as instâncias.");
      setLoading(false);
    });
  }, []);

  useEffect(() => {
    if (instanceId) void loadCatalog(instanceId);
  }, [instanceId]);

  const saveStorefrontTheme = async () => {
    if (
      !canPerform(role, "manageCatalog") ||
      !instance ||
      loading ||
      loadedCatalog.current !== instance.id
    )
      return;
    setSavingTheme(true);
    setError(null);
    try {
      await commercialCatalogRequest("theme", {
        instance_id: instance.id,
        storefront_theme: storefrontTheme,
      });
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Não foi possível salvar o tema da loja.");
    } finally {
      setSavingTheme(false);
    }
  };

  const instance = instances.find((item) => item.id === instanceId);
  const productCounts = useMemo(
    () =>
      new Map(categories.map((c) => [c.id, products.filter((p) => p.category_id === c.id).length])),
    [categories, products],
  );

  const resetCategory = () => {
    setEditingCategory(null);
    setCategoryName("");
    setCategorySlug("");
    setCategoryDescription("");
    setCategoryImage("");
    setCategoryOrder("0");
    setCategoryActive(true);
  };

  const saveCategory = async () => {
    if (
      !canPerform(role, "manageCatalog") ||
      !instanceId ||
      loading ||
      loadedCatalog.current !== instanceId
    )
      return;
    if (!categoryName.trim()) return setError("Informe o nome da categoria.");
    setSaving(true);
    setError(null);
    try {
      const payload = {
        instance_id: instanceId,
        name: categoryName.trim(),
        slug: slugify(categorySlug || categoryName),
        description: categoryDescription.trim() || null,
        image_url: categoryImage.trim() || null,
        sort_order: Number(categoryOrder) || 0,
        active: categoryActive,
        updated_at: new Date().toISOString(),
      };
      await commercialCatalogRequest("save-category", {
        instance_id: instanceId,
        id: editingCategory,
        fields: payload,
      });
      resetCategory();
      await loadCatalog(instanceId);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Não foi possível salvar a categoria.");
    } finally {
      setSaving(false);
    }
  };

  const editCategory = (category: Category) => {
    if (loading || loadedCatalog.current !== instanceId || category.instance_id !== instanceId)
      return;
    setEditingCategory(category.id);
    setCategoryName(category.name);
    setCategorySlug(category.slug);
    setCategoryDescription(category.description ?? "");
    setCategoryImage(category.image_url ?? "");
    setCategoryOrder(String(category.sort_order));
    setCategoryActive(category.active);
  };

  const removeCategory = async (category: Category) => {
    if (
      loading ||
      saving ||
      savingTheme ||
      loadedCatalog.current !== instanceId ||
      category.instance_id !== instanceId ||
      !canPerform(role, "manageCatalog") ||
      !window.confirm(`Excluir a categoria "${category.name}"? Os produtos ficarão sem categoria.`)
    )
      return;
    setSaving(true);
    setError(null);
    try {
      await commercialCatalogRequest("delete-category", {
        instance_id: instanceId,
        id: category.id,
      });
      if (editingCategory === category.id) resetCategory();
      await loadCatalog(instanceId);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Não foi possível excluir a categoria.");
    } finally {
      setSaving(false);
    }
  };

  const resetProduct = () => {
    setEditingProduct(null);
    setProductForm(emptyProduct);
  };

  const saveProduct = async () => {
    if (
      !canPerform(role, "manageCatalog") ||
      !instanceId ||
      loading ||
      loadedCatalog.current !== instanceId
    )
      return;
    if (!productForm.name.trim()) return setError("Informe o nome do produto.");
    const price = Number(productForm.price);
    if (!Number.isFinite(price) || price < 0) return setError("Informe um preço válido.");
    setSaving(true);
    setError(null);
    try {
      const metadata = {
        kind: productForm.kind,
        featured: productForm.featured,
        available: productForm.available,
        allow_half: productForm.kind === "PIZZA" && productForm.allowHalf,
      };
      const payload = {
        instance_id: instanceId,
        category_id: productForm.categoryId || null,
        name: productForm.name.trim(),
        slug: slugify(productForm.slug || productForm.name),
        description: productForm.description.trim() || null,
        image_url: productForm.imageUrl.trim() || null,
        price,
        sort_order: Number(productForm.sortOrder) || 0,
        active: productForm.active,
        metadata_patch: metadata,
        updated_at: new Date().toISOString(),
      };
      await commercialCatalogRequest("save-product", {
        instance_id: instanceId,
        id: editingProduct,
        fields: payload,
      });
      resetProduct();
      await loadCatalog(instanceId);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Não foi possível salvar o produto.");
    } finally {
      setSaving(false);
    }
  };

  const editProduct = (product: Product) => {
    if (loading || loadedCatalog.current !== instanceId || product.instance_id !== instanceId)
      return;
    const meta = product.metadata ?? {};
    setEditingProduct(product.id);
    setProductForm({
      name: product.name,
      slug: product.slug,
      categoryId: product.category_id ?? "",
      description: product.description ?? "",
      imageUrl: product.image_url ?? "",
      price: String(product.price ?? 0),
      sortOrder: String(product.sort_order),
      active: product.active,
      kind:
        meta.kind === "PIZZA" ||
        meta.kind === "BURGER" ||
        meta.kind === "SIDE" ||
        meta.kind === "DRINK" ||
        meta.kind === "COMBO"
          ? meta.kind
          : "SIMPLE",
      featured: meta.featured === true,
      available: meta.available !== false,
      allowHalf: meta.allow_half === true,
    });
  };

  const removeProduct = async (product: Product) => {
    if (
      loading ||
      saving ||
      savingTheme ||
      loadedCatalog.current !== instanceId ||
      product.instance_id !== instanceId ||
      !canPerform(role, "manageCatalog") ||
      !window.confirm(`Excluir o produto "${product.name}"?`)
    )
      return;
    setSaving(true);
    setError(null);
    try {
      await commercialCatalogRequest("delete-product", {
        instance_id: instanceId,
        id: product.id,
      });
      if (editingProduct === product.id) resetProduct();
      await loadCatalog(instanceId);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Não foi possível excluir o produto.");
    } finally {
      setSaving(false);
    }
  };

  if (!instance && !loading) {
    return (
      <MasterShell>
        <div className="mx-auto max-w-5xl px-3 py-6 sm:px-6">
          <Card className="p-8 text-center">
            <h1 className="text-xl font-semibold">Nenhuma instância disponível</h1>
            <p className="mt-2 text-sm text-muted-foreground">
              Crie uma instância antes de cadastrar um catálogo.
            </p>
          </Card>
        </div>
      </MasterShell>
    );
  }

  return (
    <MasterShell>
      <div className="mx-auto min-w-0 max-w-[1280px] space-y-5 overflow-x-hidden px-3 py-4 sm:px-6 sm:py-6">
        <section>
          <p className="text-xs font-medium tracking-wide text-muted-foreground/70">
            Gestão · Catálogo
          </p>
          <div className="mt-1 flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
            <div>
              <h1 className="font-display text-[28px] font-semibold tracking-tight sm:text-[34px]">
                Catálogo
              </h1>
              <p className="mt-1 text-sm text-muted-foreground">
                Cadastre categorias e produtos de cada instância sem misturar os dados entre lojas.
              </p>
            </div>
            <select
              value={instanceId}
              disabled={saving || savingTheme || loading}
              onChange={(e) => {
                if (groupSaving.current) return;
                ++catalogRequest.current;
                loadedCatalog.current = null;
                setCategories([]);
                setProducts([]);
                setGroupSnapshot(null);
                setLoading(true);
                resetCategory();
                resetProduct();
                setInstanceId(e.target.value);
              }}
              className="h-11 w-full rounded-xl border border-border bg-card px-3 text-sm font-medium sm:w-[360px]"
            >
              {instances.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.name} · {item.slug}
                </option>
              ))}
            </select>
          </div>
        </section>
        {error && (
          <Card className="flex items-start justify-between gap-3 border-red-200 bg-red-50 p-4 text-sm text-red-700">
            <span>{error}</span>
            <button type="button" onClick={() => setError(null)} aria-label="Fechar erro">
              <X className="h-4 w-4" />
            </button>
          </Card>
        )}
        {instance && groupSnapshot && loadedCatalog.current === instance.id && (
          <GroupEditor
            key={instance.id}
            snapshot={groupSnapshot}
            products={products}
            disabled={loading || saving || savingTheme || !canPerform(role, "manageCatalog")}
            onSave={async (id, fields) => {
              if (
                groupSaving.current ||
                loading ||
                saving ||
                savingTheme ||
                loadedCatalog.current !== instance.id ||
                !canPerform(role, "manageCatalog")
              )
                throw new Error("Catálogo indisponível para alteração.");
              groupSaving.current = true;
              setSaving(true);
              try {
                await commercialCatalogRequest("save-group", {
                  instance_id: instance.id,
                  id,
                  fields,
                });
                await loadCatalog(instance.id);
              } finally {
                groupSaving.current = false;
                setSaving(false);
              }
            }}
          />
        )}
        {instance && (
          <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_390px]">
            <div className="min-w-0 space-y-4">
              <Card className="border-border bg-card p-4 shadow-soft sm:p-5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <p className="text-[10px] font-semibold uppercase tracking-[.16em] text-muted-foreground">
                      Instância selecionada
                    </p>
                    <h2 className="mt-1 text-lg font-semibold">{instance.name}</h2>
                    <p className="text-xs text-muted-foreground">
                      {instance.slug} · {products.length} produtos · {categories.length} categorias
                    </p>
                  </div>
                  <span className="rounded-full bg-emerald-500/10 px-3 py-1 text-xs font-medium text-emerald-700">
                    {instance.status}
                  </span>
                </div>
              </Card>

              {loading ? (
                <Card className="grid min-h-40 place-items-center p-8">
                  <Loader2 className="h-6 w-6 animate-spin" />
                </Card>
              ) : (
                categories.map((category) => {
                  const open = expandedCategory === category.id;
                  const categoryProducts = products.filter((p) => p.category_id === category.id);
                  return (
                    <Card
                      key={category.id}
                      className="overflow-hidden border-border bg-card shadow-soft"
                    >
                      <button
                        type="button"
                        onClick={() => setExpandedCategory(open ? null : category.id)}
                        className="flex w-full items-center gap-3 p-4 text-left sm:p-5"
                      >
                        {category.image_url ? (
                          <img
                            src={category.image_url}
                            alt=""
                            className="h-12 w-12 shrink-0 rounded-xl object-cover"
                          />
                        ) : (
                          <div className="grid h-12 w-12 shrink-0 place-items-center rounded-xl bg-muted">
                            <ImageIcon className="h-5 w-5 text-muted-foreground" />
                          </div>
                        )}
                        <div className="min-w-0 flex-1">
                          <div className="flex flex-wrap items-center gap-2">
                            <h3 className="truncate font-semibold">{category.name}</h3>
                            <span
                              className={
                                category.active
                                  ? "rounded-full bg-emerald-500/10 px-2 py-1 text-[10px] text-emerald-700"
                                  : "rounded-full bg-muted px-2 py-1 text-[10px] text-muted-foreground"
                              }
                            >
                              {category.active ? "Ativa" : "Inativa"}
                            </span>
                          </div>
                          <p className="mt-1 text-xs text-muted-foreground">
                            {productCounts.get(category.id) ?? 0} produtos · ordem{" "}
                            {category.sort_order}
                          </p>
                        </div>
                        <ChevronDown
                          className={`h-5 w-5 shrink-0 text-muted-foreground transition-transform ${open ? "rotate-180" : ""}`}
                        />
                      </button>
                      {open && (
                        <div className="border-t border-border/60 p-3 sm:p-4">
                          {category.description && (
                            <p className="mb-4 rounded-xl bg-muted/40 p-3 text-sm leading-5 text-muted-foreground">
                              {category.description}
                            </p>
                          )}
                          <div className="space-y-2">
                            {categoryProducts.length === 0 ? (
                              <p className="rounded-xl border border-dashed p-5 text-center text-sm text-muted-foreground">
                                Nenhum produto nesta categoria.
                              </p>
                            ) : (
                              categoryProducts.map((product) => (
                                <div
                                  key={product.id}
                                  className="flex min-w-0 items-center gap-3 rounded-xl border border-border/70 p-3"
                                >
                                  {product.image_url ? (
                                    <img
                                      src={product.image_url}
                                      alt=""
                                      className="h-14 w-14 shrink-0 rounded-lg object-cover"
                                    />
                                  ) : (
                                    <div className="grid h-14 w-14 shrink-0 place-items-center rounded-lg bg-muted text-sm font-semibold text-muted-foreground">
                                      {product.name.charAt(0)}
                                    </div>
                                  )}
                                  <div className="min-w-0 flex-1">
                                    <div className="flex flex-wrap items-center gap-2">
                                      <p className="truncate text-sm font-semibold">
                                        {product.name}
                                      </p>
                                      {product.metadata?.featured === true && (
                                        <span className="rounded-full bg-amber-500/10 px-2 py-1 text-[9px] font-bold text-amber-700">
                                          Mais pedido
                                        </span>
                                      )}
                                    </div>
                                    <p className="mt-1 truncate text-xs text-muted-foreground">
                                      {money(product.price)} ·{" "}
                                      {product.active ? "Ativo" : "Inativo"}
                                    </p>
                                  </div>
                                  {canPerform(role, "manageCatalog") && (
                                    <div className="flex shrink-0 gap-1">
                                      <button
                                        type="button"
                                        onClick={() => editProduct(product)}
                                        className="rounded-lg p-2 text-muted-foreground hover:bg-muted hover:text-foreground"
                                        aria-label={`Editar ${product.name}`}
                                      >
                                        <Edit3 className="h-4 w-4" />
                                      </button>
                                      <button
                                        type="button"
                                        onClick={() => void removeProduct(product)}
                                        className="rounded-lg p-2 text-red-500 hover:bg-red-50"
                                        aria-label={`Excluir ${product.name}`}
                                      >
                                        <Trash2 className="h-4 w-4" />
                                      </button>
                                    </div>
                                  )}
                                </div>
                              ))
                            )}
                          </div>
                          {canPerform(role, "manageCatalog") && (
                            <button
                              type="button"
                              onClick={() => {
                                resetProduct();
                                setProductForm((current) => ({
                                  ...current,
                                  categoryId: category.id,
                                }));
                              }}
                              className="mt-3 flex min-h-10 w-full items-center justify-center gap-2 rounded-xl border border-dashed border-border text-xs font-medium text-muted-foreground hover:bg-muted/40"
                            >
                              <Plus className="h-4 w-4" />
                              Adicionar produto nesta categoria
                            </button>
                          )}
                        </div>
                      )}
                    </Card>
                  );
                })
              )}
              {categories.length === 0 && !loading && (
                <Card className="p-8 text-center">
                  <p className="font-medium">Comece criando a primeira categoria.</p>
                  <p className="mt-1 text-sm text-muted-foreground">
                    Ex.: Pizzas, Burgers, Batatas, Bebidas.
                  </p>
                </Card>
              )}
            </div>

            <div className="space-y-4 lg:sticky lg:top-20 lg:self-start">
              {canPerform(role, "manageCatalog") ? (
                <Card className="border-border bg-card p-5 shadow-soft">
                  <div className="flex items-start justify-between gap-3">
                    <div>
                      <p className="text-xs font-medium text-muted-foreground">
                        {editingCategory ? "Editar categoria" : "Nova categoria"}
                      </p>
                      <h2 className="mt-1 text-lg font-semibold">
                        {editingCategory ? "Atualizar categoria" : "Cadastrar categoria"}
                      </h2>
                    </div>
                    {editingCategory && (
                      <Button variant="ghost" size="sm" onClick={resetCategory}>
                        Cancelar
                      </Button>
                    )}
                  </div>
                  <div className="mt-5 space-y-3">
                    <Field label="Nome">
                      <input
                        value={categoryName}
                        onChange={(e) => setCategoryName(e.target.value)}
                        placeholder="Ex.: Batatas"
                      />
                    </Field>
                    <Field label="Slug">
                      <input
                        value={categorySlug}
                        onChange={(e) => setCategorySlug(e.target.value)}
                        placeholder="batatas"
                      />
                    </Field>
                    <Field label="Descrição curta">
                      <textarea
                        rows={3}
                        value={categoryDescription}
                        onChange={(e) => setCategoryDescription(e.target.value)}
                        placeholder="Acompanhamentos crocantes..."
                      />
                    </Field>
                    <Field label="Imagem da categoria (URL)">
                      <input
                        value={categoryImage}
                        onChange={(e) => setCategoryImage(e.target.value)}
                        placeholder="https://..."
                      />
                    </Field>
                    <div className="grid grid-cols-2 gap-3">
                      <Field label="Ordem">
                        <input
                          type="number"
                          value={categoryOrder}
                          onChange={(e) => setCategoryOrder(e.target.value)}
                        />
                      </Field>
                      <label className="flex items-end gap-2 pb-2 text-sm">
                        <input
                          type="checkbox"
                          checked={categoryActive}
                          onChange={(e) => setCategoryActive(e.target.checked)}
                        />{" "}
                        Ativa
                      </label>
                    </div>
                    <Button
                      className="min-h-11 w-full"
                      onClick={() => void saveCategory()}
                      disabled={saving}
                    >
                      {saving ? (
                        <Loader2 className="h-4 w-4 animate-spin" />
                      ) : editingCategory ? (
                        <Save className="h-4 w-4" />
                      ) : (
                        <Plus className="h-4 w-4" />
                      )}
                      {editingCategory ? "Salvar categoria" : "Cadastrar categoria"}
                    </Button>
                    <div className="border-t border-border/60 pt-3 space-y-2">
                      {categories.map((category) => (
                        <div key={category.id} className="flex items-center gap-2">
                          <span className="min-w-0 flex-1 truncate text-xs">{category.name}</span>
                          <button
                            type="button"
                            onClick={() => editCategory(category)}
                            className="rounded-lg p-1.5 text-muted-foreground hover:bg-muted"
                          >
                            <Edit3 className="h-3.5 w-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => void removeCategory(category)}
                            className="rounded-lg p-1.5 text-red-500 hover:bg-red-50"
                          >
                            <Trash2 className="h-3.5 w-3.5" />
                          </button>
                        </div>
                      ))}
                    </div>
                  </div>
                </Card>
              ) : (
                <Card className="p-5">
                  <p className="font-semibold">Modo consulta</p>
                  <p className="mt-1 text-sm text-muted-foreground">
                    Seu perfil pode visualizar o catálogo, mas não alterá-lo.
                  </p>
                </Card>
              )}

              {canPerform(role, "manageCatalog") &&
                (editingProduct || productForm.name || productForm.categoryId) && (
                  <Card className="border-border bg-card p-5 shadow-soft">
                    <div className="flex items-start justify-between gap-3">
                      <div>
                        <p className="text-xs font-medium text-muted-foreground">
                          {editingProduct ? "Editar produto" : "Novo produto"}
                        </p>
                        <h2 className="mt-1 text-lg font-semibold">
                          {editingProduct ? "Atualizar item" : "Cadastrar item"}
                        </h2>
                      </div>
                      <Button variant="ghost" size="sm" onClick={resetProduct}>
                        Cancelar
                      </Button>
                    </div>
                    <div className="mt-5 space-y-3">
                      <Field label="Nome">
                        <input
                          value={productForm.name}
                          onChange={(e) => setProductForm((c) => ({ ...c, name: e.target.value }))}
                          placeholder="Ex.: Batata da Casa"
                        />
                      </Field>
                      <Field label="Slug">
                        <input
                          value={productForm.slug}
                          onChange={(e) => setProductForm((c) => ({ ...c, slug: e.target.value }))}
                          placeholder="batata-da-casa"
                        />
                      </Field>
                      <Field label="Categoria">
                        <select
                          value={productForm.categoryId}
                          onChange={(e) =>
                            setProductForm((c) => ({ ...c, categoryId: e.target.value }))
                          }
                        >
                          <option value="">Sem categoria</option>
                          {categories.map((c) => (
                            <option key={c.id} value={c.id}>
                              {c.name}
                            </option>
                          ))}
                        </select>
                      </Field>
                      <Field label="Descrição">
                        <textarea
                          rows={3}
                          value={productForm.description}
                          onChange={(e) =>
                            setProductForm((c) => ({ ...c, description: e.target.value }))
                          }
                          placeholder="Descrição que aparecerá no cardápio."
                        />
                      </Field>
                      <Field label="Imagem do produto (URL)">
                        <input
                          value={productForm.imageUrl}
                          onChange={(e) =>
                            setProductForm((c) => ({ ...c, imageUrl: e.target.value }))
                          }
                          placeholder="https://..."
                        />
                      </Field>
                      <div className="grid grid-cols-2 gap-3">
                        <Field label="Preço">
                          <input
                            type="number"
                            min="0"
                            step="0.01"
                            value={productForm.price}
                            onChange={(e) =>
                              setProductForm((c) => ({ ...c, price: e.target.value }))
                            }
                          />
                        </Field>
                        <Field label="Ordem">
                          <input
                            type="number"
                            value={productForm.sortOrder}
                            onChange={(e) =>
                              setProductForm((c) => ({ ...c, sortOrder: e.target.value }))
                            }
                          />
                        </Field>
                      </div>
                      <Field label="Tipo de produto">
                        <select
                          value={productForm.kind}
                          onChange={(e) =>
                            setProductForm((c) => ({
                              ...c,
                              kind: e.target.value as ProductForm["kind"],
                            }))
                          }
                        >
                          <option value="SIMPLE">Produto geral</option>
                          <option value="PIZZA">Pizza</option>
                          <option value="BURGER">Hambúrguer</option>
                          <option value="SIDE">Acompanhamento</option>
                          <option value="DRINK">Bebida</option>
                          <option value="COMBO">Combo (checkout ainda não admitido)</option>
                        </select>
                      </Field>
                      <div className="grid grid-cols-2 gap-2 text-xs">
                        <CheckField
                          label="Ativo"
                          checked={productForm.active}
                          onChange={(v) => setProductForm((c) => ({ ...c, active: v }))}
                        />
                        <CheckField
                          label="Disponível"
                          checked={productForm.available}
                          onChange={(v) => setProductForm((c) => ({ ...c, available: v }))}
                        />
                        <CheckField
                          label="Mais pedido"
                          checked={productForm.featured}
                          onChange={(v) => setProductForm((c) => ({ ...c, featured: v }))}
                        />
                        {productForm.kind === "PIZZA" && (
                          <CheckField
                            label="Permite meia (contrato futuro)"
                            checked={productForm.allowHalf}
                            onChange={(v) => setProductForm((c) => ({ ...c, allowHalf: v }))}
                          />
                        )}
                      </div>
                      <Button
                        className="min-h-11 w-full"
                        onClick={() => void saveProduct()}
                        disabled={saving}
                      >
                        {saving ? (
                          <Loader2 className="h-4 w-4 animate-spin" />
                        ) : (
                          <Save className="h-4 w-4" />
                        )}
                        {editingProduct ? "Salvar produto" : "Cadastrar produto"}
                      </Button>
                    </div>
                  </Card>
                )}
            </div>
          </div>
        )}
      </div>
    </MasterShell>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <label className="block">
      <span className="mb-1.5 block text-xs font-medium text-muted-foreground">{label}</span>
      <div className="[&_input]:h-10 [&_input]:w-full [&_input]:rounded-lg [&_input]:border [&_input]:border-border [&_input]:bg-muted/50 [&_input]:px-3 [&_input]:text-sm [&_textarea]:w-full [&_textarea]:rounded-lg [&_textarea]:border [&_textarea]:border-border [&_textarea]:bg-muted/50 [&_textarea]:px-3 [&_textarea]:py-2.5 [&_select]:h-10 [&_select]:w-full [&_select]:rounded-lg [&_select]:border [&_select]:border-border [&_select]:bg-card [&_select]:px-3 [&_select]:text-sm">
        {children}
      </div>
    </label>
  );
}

function CheckField({
  label,
  checked,
  onChange,
}: {
  label: string;
  checked: boolean;
  onChange: (value: boolean) => void;
}) {
  return (
    <label className="flex items-center gap-2 rounded-lg bg-muted/40 p-2">
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} />
      <span>{label}</span>
    </label>
  );
}
