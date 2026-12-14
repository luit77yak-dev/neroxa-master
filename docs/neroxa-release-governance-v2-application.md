# NEROXA — aplicação da governança V2 à operação individual

14/12/2026 — Diretriz de direção, conforme solicitação expressa do fundador nesta conversa. Complementa `docs/neroxa-release-governance-v2.md`. Não é recibo de teste, assinatura de terceiro, autorização de execução ou aprovação GO.

## Regra administrativa sucessora

A NEROXA opera com um único responsável técnico humano. Para decisões futuras, inclusive a decisão de release a ser preparada para Proposal Only, a política interna não exige, por si só, a contratação de um segundo profissional humano. Exige revisão técnica documentada, proporcional ao risco, e decisão explícita e rastreável do fundador sobre as evidências e os riscos. Codex pode fornecer análise técnica adicional; ChatGPT pode conferir evidências e inconsistências; nenhum deles é um revisor humano. `luit77yak-dev` e `dev-luizt5` são contas do mesmo fundador; a segunda aprovação é administrativa.

A redação anterior que impõe independência humana apenas como condição administrativa interna deve ser tratada como condição histórica da decisão original, não como requisito universal da organização para toda nova decisão. As decisões e manifestos congelados continuam intactos e HOLD; esta diretriz não os transforma em GO. A decisão sucessora deve identificar os artefatos exatos, analisar as condições específicas originais e demonstrar que a condição administrativa substituída não é exigência externa, técnica, contratual ou proteção vigente do GitHub/ambiente. Se houver exigência vinculante, ela permanece. Não alterar ou contornar verificações executáveis, proteção de branch, ambientes, assinaturas, identidade, ACL, RLS, MFA, isolamento ou limites de acesso. Não preencher aprovação independente fictícia.

## Primeiro escopo de aplicação: Master Proposal Only

PR #115, head `9eb893cb18a018bf79fed5019f86f97568815141`, base observada `d3b62c34a3146a6c645aafbb5695c098d29985b9`. CI 49341898033 SUCCESS e aprovação administrativa dev-luizt5 em 14/12/2026 às 14h02 BRT. O commit adicional de formatação altera os 11 arquivos identificados pelo CI anterior; a equivalência exclusivamente de formatação foi relatada pelo Codex, não reexecutada neste registro. A promoção acumulada requer avaliação de impacto. PRs #113 e #114 não fazem parte desta primeira etapa.

Objetivo: proposta oficial e decisão do titular da Promissão, sem contrato definitivo, assinatura, provisionamento, abertura Food ou cobrança. R$149,90 na entrega documentada e R$99,90 após aceite operacional expresso.

Evidências existentes a reutilizar: base d0032e7, PROD R2, resultados do clone R5 (paridade, instalação e reversão PASS; cobertura real zero, resultado histórico BLOCKED; não declarar PASS para cobertura inexistente), auditoria focal Codex f42e516 e CI exato 9eb893c. Não solicitar nova homologação de evidência inalterada sem risco ou lacuna material. R2 e a unidade base têm manifestos próprios; hashes e correspondência precisam ser conferidos. A documentação de #113 e #114 pode informar a avaliação, mas não prova que seus deltas estejam presentes em #115.

## Pendências reais para decisão sucessora

1. Verificar regras e proteções externas aplicáveis e o caráter das condições específicas dos artefatos. A ferramenta usada para este registro não oferece leitura direta de todas as proteções GitHub/Environment; não declarar essa verificação concluída.
2. Consolidar revisão técnica de impacto acumulado e cobertura dos caminhos legados efetivamente modificados para o escopo da #115, com análise dos erros TypeScript preexistentes que sejam relevantes. Validar identidade dos SQLs e do Worker exato. Registrar risco residual e decisão específica do fundador, sem assinatura ou aprovação atribuída a terceiro.
3. Confirmar na janela o backup recuperável, catálogo, dependências, ACL, papéis, RLS, triggers, TLS verify-full, identidade do banco, ausência de migrações concorrentes, limites de locks e plano de retorno. Instalação fechada e leitura posterior somente com decisão válida; sem apagar histórico.
4. Qualificar Access, Auth real, recuperação e Hyperdrive dedicado em ambiente hospedado antes de abertura; preservar separação entre Master e proprietário, privilégio mínimo e Data API fechada. Autorizar o envio somente após identidade e isolamento comprovados.

Estado: alteração de diretriz administrativa documentada; decisão específica de instalação ainda HOLD. Não exige nova PR funcional, repetição de aprovações administrativas ou mudança em pacote congelado. Não houve merge, deploy, execução SQL, concessão de acesso ou alteração de controle técnico.
