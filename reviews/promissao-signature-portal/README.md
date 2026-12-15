# Portal autenticado — composição da assinatura bilateral

HOLD. Base: PR #122 com PROMISSAO_SIGNATURE_COMPOSITION_FOCUSED_PASS no run 49637270329. Não repetir esse ensaio sem mudança SQL.

A nova função de servidor reviewedSignatureAction é separada do transporte de proposta. Verifica sessão real, AAL2, canal e ação, e encaminha somente às cinco funções privadas do PR #122 usando os bindings existentes. Nunca usa o dispatcher amplo. Os gates existentes de proposta permanecem. A rota externa de assinatura exige NEROXA_OWNER_SIGNATURE_ENABLED, NEROXA_CONTRACT_DRAFT_ID e NEROXA_OWNER_SIGNATURE_ACTION_PATH, além dos gates específicos do adaptador. GET/HEAD aceita somente /assinar-contrato com customId exato; POST somente no endpoint fixado e mesma origem. Não aceita token legado, review=provider, treinamento, aceite operacional ou outros IDs. A aplicação e o SQL também validam o papel e sessão.

O Master tem emissão com confirmação explícita e MFA, recuperação do link autenticado e revisão/assinatura da NEROXA. O cliente lê o instrumento integral, confere o SHA-256 e assina após confirmação. A tela lê o recibo completo de cada etapa e o estado retornado pelo banco; não trata ok isolado como prova. Sem envio automático de link, assinatura automática, ativação ou cobrança.

Antes de qualquer upload/ativação: CI, build Workers, inspeção do manifesto e revalidação dos dois caminhos serverFn (proposta já aprovada e assinatura nova), bindings e allowlist efetivos, ensaio navegador com contas sintéticas, restauração isolada integral com triggers e ACL reais, concorrência e revogação, verificação independente e instrumento legal completo. Não criar aprovação real ou grant por causa de CI. As flags novas permanecem ausentes/desligadas. Portal antigo e Master produtivo preservados.

Implantação R$ 149,90 na entrega; mensalidade R$ 99,90 após aceite operacional expresso. Sem autorização para iniciar cobrança.
