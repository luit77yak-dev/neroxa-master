// Unmounted review component. Do not register a route before independent admission.
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { paymentTokenReview, requestCheckoutReview } from "./orders-checkout-review";

export function OrdersCheckoutReview() {
  const attempted = useRef(false);
  const [state, setState] = useState<"idle" | "pending" | "failed">("idle");
  const proceed = async () => {
    if (attempted.current) return;
    attempted.current = true;
    setState("pending");
    try {
      const token = paymentTokenReview(window.location.hash);
      if (!token) throw new Error("Link inválido.");
      window.history.replaceState(window.history.state, "", window.location.pathname);
      const destination = await requestCheckoutReview(token);
      window.location.assign(destination);
    } catch {
      setState("failed");
    }
  };
  return (
    <Card className="mx-auto max-w-lg space-y-4 p-6">
      <h1 className="text-xl font-semibold">Pagamento NEROXA</h1>
      <p className="text-sm text-muted-foreground">
        Continue para o Mercado Pago. O valor será definido pela cobrança vinculada no servidor.
      </p>
      <Button disabled={state !== "idle"} onClick={() => void proceed()}>
        {state === "pending" ? "Preparando checkout..." : "Continuar para pagamento"}
      </Button>
      {state === "failed" && (
        <p role="alert" className="text-sm text-muted-foreground">
          Checkout não confirmado. Solicite a conferência da cobrança antes de tentar novamente.
        </p>
      )}
    </Card>
  );
}
