import { useEffect, useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { Globe2, Loader2, RefreshCw } from "lucide-react";
import {
  getNeroxaPlatformAccess,
  listNeroxaClients,
  listNeroxaClientInstances,
  listNeroxaInstanceDomains,
  type NeroxaPlatformRole,
  type NeroxaSystemDomain,
} from "@/features/master/clients/services";
import { canPerform } from "@/features/master/permissions";
import {
  createDomain,
  deleteDomain,
  updateDomain,
  validateDomainDns,
  transitionDomainStatus,
  type DomainStatus,
} from "@/features/master/domains/services";
import { Button } from "@/components/ui/button";
import { MasterShell } from "@/features/master/shell/MasterShell";

export const Route = createFileRoute("/master-dominios")({
  component: MasterDominios,
});

type DomainRow = NeroxaSystemDomain & {
  instanceName: string;
  instanceSlug: string;
  instanceStatus: "PROVISIONING" | "ACTIVE" | "SUSPENDED" | "ARCHIVED";
};

const statusLabel: Record<DomainStatus, string> = {
  PENDING: "Pendente",
  VERIFYING: "Em validação",
  VERIFIED: "Validado",
  FAILED: "Falhou",
  DISABLED: "Desativado",
};

const statusClass: Record<DomainStatus, string> = {
  PENDING: "bg-amber-50 text-amber-700",
  VERIFYING: "bg-blue-50 text-blue-700",
  VERIFIED: "bg-success/10 text-success",
  FAILED: "bg-red-50 text-red-700",
  DISABLED: "bg-muted text-muted-foreground",
};

function MasterDominios() {
  const params = typeof window === "undefined" ? null : new URLSearchParams(window.location.search);
  const contextClientId = params?.get("clientId") ?? null;
  const contextOrganizationId = params?.get("organizationId") ?? null;
  const [domains, setDomains] = useState<DomainRow[]>([]);
  const [instances, setInstances] = useState<
    Array<{ id: string; name: string; slug: string; status: DomainRow["instanceStatus"] }>
  >([]);
  const [showCreate, setShowCreate] = useState(false);
  const [editing, setEditing] = useState<DomainRow | null>(null);
  const [domainDraft, setDomainDraft] = useState("");
  const [instanceDraft, setInstanceDraft] = useState("");
  const [primaryDraft, setPrimaryDraft] = useState(false);
  const [role, setRole] = useState<NeroxaPlatformRole | null>(null);
  const [loading, setLoading] = useState(true);
  const [working, setWorking] = useState<string | null>(null);
  const [dnsResult, setDnsResult] = useState<
    Record<
      string,
      {
        ok: boolean;
        message: string;
        records: { a: string[]; cname: string[]; nameservers: string[] };
      }
    >
  >({});
  const [error, setError] = useState<string | null>(null);
  const [statusFilter, setStatusFilter] = useState<DomainStatus | "ALL">("ALL");

  async function load() {
    setLoading(true);
    setError(null);

    try {
      const access = await getNeroxaPlatformAccess();
      if (!access?.active) throw new Error("Acesso restrito à equipe Neroxa.");
      setRole(access.role);

      const clients = await listNeroxaClients();
      const rows: DomainRow[] = [];
      const allInstances: Array<{
        id: string;
        name: string;
        slug: string;
        status: DomainRow["instanceStatus"];
      }> = [];
      const scopedClients = contextOrganizationId
        ? clients.filter((client) => client.organization_id === contextOrganizationId)
        : contextClientId
          ? clients.filter((client) => client.id === contextClientId)
          : clients;

      for (const client of scopedClients) {
        const clientInstances = await listNeroxaClientInstances(client.organization_id);
        allInstances.push(
          ...clientInstances.map((instance) => ({
            id: instance.id,
            name: instance.name,
            slug: instance.slug,
            status: instance.status,
          })),
        );
        for (const instance of clientInstances) {
          const instanceDomains = await listNeroxaInstanceDomains(instance.id);
          rows.push(
            ...instanceDomains.map((domain) => ({
              ...domain,
              instanceName: instance.name,
              instanceSlug: instance.slug,
              instanceStatus: instance.status,
            })),
          );
        }
      }

      setDomains(rows);
      setInstances(allInstances);
    } catch (loadError) {
      setError(
        loadError instanceof Error ? loadError.message : "Não foi possível carregar os domínios.",
      );
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  function openCreate() {
    const first = instances.find((instance) => instance.status !== "ARCHIVED");
    setEditing(null);
    setDomainDraft("");
    setInstanceDraft(first?.id ?? "");
    setPrimaryDraft(false);
    setShowCreate(true);
  }

  function openEdit(domain: DomainRow) {
    setShowCreate(false);
    setEditing(domain);
    setDomainDraft(domain.domain);
    setInstanceDraft(domain.system_instance_id);
    setPrimaryDraft(domain.is_primary);
  }

  async function saveDomain() {
    setWorking("domain-form");
    setError(null);
    try {
      if (editing) {
        await updateDomain({ domainId: editing.id, domain: domainDraft, isPrimary: primaryDraft });
      } else {
        if (!instanceDraft) throw new Error("Selecione a instância do domínio.");
        await createDomain({
          instanceId: instanceDraft,
          domain: domainDraft,
          isPrimary: primaryDraft,
        });
      }
      setShowCreate(false);
      setEditing(null);
      await load();
    } catch (saveError) {
      setError(
        saveError instanceof Error ? saveError.message : "Não foi possível salvar o domínio.",
      );
    } finally {
      setWorking(null);
    }
  }

  async function removeDomain(domain: DomainRow) {
    if (!window.confirm(`Excluir o domínio ${domain.domain}? Esta ação não pode ser desfeita.`))
      return;
    setWorking(domain.id);
    setError(null);
    try {
      await deleteDomain(domain.id);
      await load();
    } catch (deleteError) {
      setError(
        deleteError instanceof Error ? deleteError.message : "Não foi possível excluir o domínio.",
      );
    } finally {
      setWorking(null);
    }
  }

  async function validateDns(domain: DomainRow) {
    setWorking(domain.id);
    setError(null);

    try {
      await transitionDomainStatus(domain.id, "VERIFYING");
      const result = await validateDomainDns(domain.id, domain.domain);

      setDnsResult((current) => ({
        ...current,
        [domain.id]: {
          ok: result.ok,
          message:
            result.message ??
            (result.ok
              ? "DNS configurado para a Vercel."
              : "O DNS ainda não aponta para a configuração esperada da Vercel."),
          records: result.records ?? { a: [], cname: [], nameservers: [] },
        },
      }));

      if (!result.ok) {
        const detected = [
          ...(result.records?.a ?? []).map((value) => `A: ${value}`),
          ...(result.records?.cname ?? []).map((value) => `CNAME: ${value}`),
        ].join(", ");
        setError(
          result.message ?? `Validação DNS falhou.${detected ? ` Detectado: ${detected}.` : ""}`,
        );
      }

      await load();
    } catch (changeError) {
      setError(
        changeError instanceof Error ? changeError.message : "Não foi possível validar o DNS.",
      );
      try {
        const current = domains.find((item) => item.id === domain.id);
        if (current?.status === "VERIFYING") {
          await transitionDomainStatus(domain.id, "FAILED");
        }
      } catch {
        // Preserve the original validation error; the status can be retried manually.
      }
      await load();
    } finally {
      setWorking(null);
    }
  }
  async function changeStatus(domain: DomainRow, nextStatus: DomainStatus) {
    setWorking(domain.id);
    setError(null);

    try {
      await transitionDomainStatus(domain.id, nextStatus);
      await load();
    } catch (changeError) {
      setError(
        changeError instanceof Error
          ? changeError.message
          : "Não foi possível atualizar o status do domínio.",
      );
    } finally {
      setWorking(null);
    }
  }

  const canManage = canPerform(role, "manageSystems");
  const visibleDomains = domains.filter(
    (domain) => statusFilter === "ALL" || domain.status === statusFilter,
  );

  return (
    <MasterShell>
      <div className="min-w-0 space-y-5 overflow-x-hidden p-3 sm:space-y-6 sm:p-6 lg:p-8">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-xs font-medium tracking-wide text-muted-foreground/70">Sistema</p>
            <h1 className="font-display text-[28px] leading-tight font-semibold tracking-tight sm:text-[32px] text-foreground">
              Domínios
            </h1>
            <p className="mt-1 text-sm text-muted-foreground">
              Acompanhe e valide os domínios vinculados às instâncias dos clientes.
            </p>
          </div>
          <div className="flex flex-wrap gap-2 sm:justify-end">
            {canManage && (
              <Button
                onClick={openCreate}
                disabled={loading || instances.every((instance) => instance.status === "ARCHIVED")}
              >
                Adicionar domínio
              </Button>
            )}
            <Button variant="outline" onClick={() => void load()} disabled={loading}>
              <RefreshCw className="mr-2 h-4 w-4" />
              Atualizar
            </Button>
          </div>
        </div>

        {error && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {(
            [
              ["Total", domains.length, "bg-slate-950 text-white"],
              [
                "Validados",
                domains.filter((item) => item.status === "VERIFIED").length,
                "bg-emerald-50 text-emerald-800",
              ],
              [
                "Pendentes",
                domains.filter((item) => item.status === "PENDING" || item.status === "VERIFYING")
                  .length,
                "bg-amber-50 text-amber-800",
              ],
              [
                "Falhas",
                domains.filter((item) => item.status === "FAILED").length,
                "bg-red-50 text-red-800",
              ],
            ] as const
          ).map(([label, value, tone]) => (
            <div key={label} className={`rounded-xl border border-border p-4 ${tone}`}>
              <p className="text-xs font-medium opacity-75">{label}</p>
              <p className="mt-1 text-2xl font-semibold">{value}</p>
            </div>
          ))}
        </div>

        <div className="overflow-hidden rounded-2xl border border-border bg-card shadow-soft">
          <div className="flex flex-col gap-3 border-b border-border px-4 py-4 sm:flex-row sm:items-center sm:justify-between sm:px-5">
            <div>
              <p className="text-sm font-semibold text-foreground">Domínios cadastrados</p>
              <p className="text-xs text-muted-foreground">
                {visibleDomains.length} de {domains.length} domínio(s)
              </p>
            </div>
            <select
              aria-label="Filtrar domínios por status"
              value={statusFilter}
              onChange={(event) => setStatusFilter(event.target.value as DomainStatus | "ALL")}
              className="h-10 w-full rounded-lg border border-border bg-card px-3 text-sm sm:w-auto"
            >
              <option value="ALL">Todos os status</option>
              {Object.entries(statusLabel).map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </select>
          </div>

          {loading ? (
            <div className="flex items-center gap-2 p-8 text-sm text-muted-foreground">
              <Loader2 className="h-4 w-4 animate-spin" /> Carregando domínios…
            </div>
          ) : visibleDomains.length === 0 ? (
            <div className="p-10 text-center">
              <Globe2 className="mx-auto h-8 w-8 text-slate-300" />
              <p className="mt-3 text-sm font-medium text-foreground/80">
                Nenhum domínio cadastrado
              </p>
              <p className="mt-1 text-xs text-muted-foreground">
                Ajuste o filtro ou cadastre um domínio na instância para iniciar a validação.
              </p>
            </div>
          ) : (
            <div className="divide-y divide-border">
              {visibleDomains.map((domain) => {
                const disabled = working === domain.id || domain.instanceStatus === "ARCHIVED";
                const canStart =
                  canManage &&
                  !disabled &&
                  ["PENDING", "FAILED", "DISABLED"].includes(domain.status);
                const canDisable =
                  canManage && !disabled && domain.status === "VERIFIED" && !domain.is_primary;
                const canDelete =
                  canManage && !disabled && domain.status === "DISABLED" && !domain.is_primary;

                return (
                  <div
                    key={domain.id}
                    className="flex min-w-0 flex-col gap-3 px-4 py-4 sm:px-5 lg:flex-row lg:items-center lg:justify-between"
                  >
                    <div className="min-w-0">
                      <p className="truncate font-medium text-foreground">{domain.domain}</p>
                      <p className="mt-1 text-xs text-muted-foreground">
                        {domain.instanceName} · {domain.instanceSlug}
                        {domain.is_primary ? " · Principal" : ""}
                      </p>
                      {domain.verified_at && (
                        <p className="mt-1 text-[11px] text-muted-foreground/70">
                          Validado em {new Date(domain.verified_at).toLocaleString("pt-BR")}
                        </p>
                      )}
                    </div>

                    <div className="flex flex-wrap items-center gap-2">
                      <span
                        className={`rounded-full px-2.5 py-1 text-xs font-medium ${statusClass[domain.status]}`}
                      >
                        {statusLabel[domain.status]}
                      </span>

                      {canStart && (
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={disabled}
                          onClick={() => void validateDns(domain)}
                        >
                          <RefreshCw className="mr-1.5 h-3.5 w-3.5" />
                          {domain.status === "FAILED" ? "Validar novamente" : "Validar DNS"}
                        </Button>
                      )}

                      {canManage && !disabled && (
                        <Button
                          size="sm"
                          variant="ghost"
                          disabled={disabled}
                          onClick={() => openEdit(domain)}
                        >
                          Editar
                        </Button>
                      )}

                      {canDelete && (
                        <Button
                          size="sm"
                          variant="ghost"
                          disabled={disabled}
                          onClick={() => void removeDomain(domain)}
                        >
                          Excluir
                        </Button>
                      )}

                      {canDisable && (
                        <Button
                          size="sm"
                          variant="ghost"
                          disabled={disabled}
                          onClick={() => void changeStatus(domain, "DISABLED")}
                        >
                          Desativar
                        </Button>
                      )}

                      {dnsResult[domain.id] && (
                        <div
                          className={`w-full rounded-lg border p-3 text-xs lg:w-auto lg:max-w-md ${dnsResult[domain.id].ok ? "border-emerald-200 bg-success/10 text-emerald-800" : "border-red-200 bg-red-50 text-red-700"}`}
                        >
                          <p className="font-medium">{dnsResult[domain.id].message}</p>
                          <p className="mt-1">
                            A: {dnsResult[domain.id].records.a.join(", ") || "—"}
                          </p>
                          <p>CNAME: {dnsResult[domain.id].records.cname.join(", ") || "—"}</p>
                        </div>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>

        {(showCreate || editing) && (
          <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/40 p-4">
            <div className="w-full max-w-lg rounded-xl bg-card p-6 shadow-xl">
              <div className="flex flex-wrap items-start justify-between gap-2">
                <div>
                  <h2 className="text-lg font-semibold text-foreground">
                    {editing ? "Editar domínio" : "Adicionar domínio"}
                  </h2>
                  <p className="mt-1 text-xs text-muted-foreground">
                    Use apenas o hostname, sem protocolo ou caminho.
                  </p>
                </div>
                <Button
                  variant="ghost"
                  onClick={() => {
                    setShowCreate(false);
                    setEditing(null);
                  }}
                >
                  Fechar
                </Button>
              </div>
              <div className="mt-5 space-y-4">
                {!editing && (
                  <label className="block text-sm font-medium text-foreground/80">
                    Instância
                    <select
                      value={instanceDraft}
                      onChange={(event) => setInstanceDraft(event.target.value)}
                      className="mt-1 h-10 w-full rounded-md border border-border bg-card px-3 text-sm"
                    >
                      <option value="">Selecione...</option>
                      {instances
                        .filter((instance) => instance.status !== "ARCHIVED")
                        .map((instance) => (
                          <option key={instance.id} value={instance.id}>
                            {instance.name} · {instance.slug}
                          </option>
                        ))}
                    </select>
                  </label>
                )}
                <label className="block text-sm font-medium text-foreground/80">
                  Domínio
                  <input
                    value={domainDraft}
                    onChange={(event) => setDomainDraft(event.target.value)}
                    placeholder="cliente.com.br"
                    className="mt-1 h-10 w-full rounded-md border border-border px-3 text-sm"
                  />
                </label>
                <label className="flex items-center gap-2 text-sm text-foreground/80">
                  <input
                    type="checkbox"
                    checked={primaryDraft}
                    onChange={(event) => setPrimaryDraft(event.target.checked)}
                  />
                  Definir como domínio principal
                </label>
                <div className="flex flex-wrap justify-end gap-2">
                  <Button
                    variant="outline"
                    onClick={() => {
                      setShowCreate(false);
                      setEditing(null);
                    }}
                  >
                    Cancelar
                  </Button>
                  <Button onClick={() => void saveDomain()} disabled={working === "domain-form"}>
                    {working === "domain-form" ? "Salvando..." : "Salvar domínio"}
                  </Button>
                </div>
              </div>
            </div>
          </div>
        )}
      </div>
    </MasterShell>
  );
}
