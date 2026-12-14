import { useEffect, useState } from "react";
import { createFileRoute } from "@tanstack/react-router";
import { MasterLogin } from "@/features/master/shell/MasterLogin";
import { ProposalPasswordRecovery } from "@/features/master/commercial/ProposalPasswordRecovery";
import { proposalRecoveryId } from "@/features/master/commercial/proposal-recovery";

export const Route = createFileRoute("/master-recovery")({
  component: MasterRecoveryPage,
});

function MasterRecoveryPage() {
  const [query, setQuery] = useState<{ id: string | null | undefined } | null>(null);

  useEffect(() => {
    setQuery({ id: proposalRecoveryId(window.location.search) });
  }, []);

  if (!query) return <main className="p-6 text-sm">Carregando...</main>;
  if (query.id === null) return <main className="p-6">Link de recuperação inválido.</main>;
  if (query.id === undefined) return <MasterLogin recoveryPage />;
  return <ProposalPasswordRecovery id={query.id} />;
}
