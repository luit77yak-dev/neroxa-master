// Local runtime harness only. Not included in the Master application bundle.
import {
  withProposalBinding,
  proposalConnectionString,
} from "../../src/features/master/commercial/proposal-private-binding.server";
import { privateProposalQuery } from "../../src/features/master/commercial/proposal-private-driver.server";
import { executePrivateProposalAction } from "../../src/features/master/commercial/proposal-private-transport";
import { verifiedCommercialClaims } from "../../src/features/master/commercial/custom-commercial-transport";

export default {
  async fetch(request: Request, env: unknown) {
    try {
      let missingBindingDenied = false;
      try {
        withProposalBinding({}, proposalConnectionString);
      } catch {
        missingBindingDenied = true;
      }
      const values = await Promise.all(
        ["fixture-A", "fixture-B"].map((connectionString) =>
          withProposalBinding({ NEROXA_PROMISSAO_DB: { connectionString } }, async () => {
            await Promise.resolve();
            return proposalConnectionString();
          }),
        ),
      );
      const bindingIsolation = values[0] === "fixture-A" && values[1] === "fixture-B";
      const pid = "75000000-0000-4000-8000-000000000001";
      const org = "30000000-0000-4000-8000-000000000001";
      const operator = "10000000-0000-4000-8000-000000000001";
      const session = "20000000-0000-4000-8000-000000000001";
      const now = Math.floor(Date.now() / 1000);
      const claims = verifiedCommercialClaims(
        {
          sub: operator,
          session_id: session,
          role: "authenticated",
          aud: "authenticated",
          iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
          aal: "aal2",
          exp: now + 120,
        },
        operator,
        operator,
        now,
      );
      const config = {
        NEROXA_PROMISSAO_TRANSPORT_ENABLED: "true",
        NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
        NEROXA_PROPOSAL_ONLY_ENABLED: "true",
        NEROXA_PROMISSAO_OPERATOR_ID: operator,
        NEROXA_PROMISSAO_SESSION_ID: session,
        NEROXA_PROPOSAL_ONLY_ID: pid,
        NEROXA_PROPOSAL_ONLY_CLIENT_ID: org,
        NEROXA_PROMISSAO_STARTS_AT: String(now - 1),
        NEROXA_PROMISSAO_EXPIRES_AT: String(now + 60),
      };
      const call = new Request(new URL("/_serverFn/local-probe", request.url), {
        method: "POST",
        headers: { origin: "https://master.neroxa.ia.br" },
      });
      let operatorScope = false;
      await withProposalBinding(env, async () => {
        const result = await executePrivateProposalAction(
          call,
          { action: "send_proposal", id: pid },
          claims,
          config,
          privateProposalQuery,
          now,
        );
        if (result.id !== pid || result.status !== "SENT" || result.billing_started !== false) {
          throw new Error("invalid receipt");
        }
        let calls = 0;
        try {
          await executePrivateProposalAction(
            call,
            { action: "send_proposal", id: pid },
            { ...claims, session_id: org },
            config,
            async (...args) => {
              calls++;
              return privateProposalQuery(...args);
            },
            now,
          );
        } catch {
          operatorScope = calls === 0;
        }
      });
      return Response.json({
        bindingIsolation,
        missingBindingDenied,
        operatorScope,
        driverReceipt: true,
      });
    } catch {
      return new Response("RUNTIME_PROBE_FAILED", { status: 500 });
    }
  },
};
