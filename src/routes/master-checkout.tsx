import { createFileRoute, Link } from "@tanstack/react-router";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { MasterShell } from "@/features/master/shell/MasterShell";

export const Route = createFileRoute("/master-checkout")({ component: MasterCheckoutPage });

function MasterCheckoutPage() {
  return (
    <MasterShell>
      <main className="mx-auto max-w-3xl space-y-4 p-6">
        <h1 className="text-2xl font-semibold">Checkout Mercado Pago</h1>
        <Card className="space-y-3 p-6">
          <p className="font-medium">Integração ainda não liberada.</p>
          <p className="text-sm text-muted-foreground">
            O checkout anterior foi desativado. A nova integração depende de uma cobrança
            vinculada ao contrato assinado e de confirmação segura pelo servidor.
          </p>
          <Link to="/master">
            <Button variant="outline">Voltar ao Master</Button>
          </Link>
        </Card>
      </main>
    </MasterShell>
  );
}
