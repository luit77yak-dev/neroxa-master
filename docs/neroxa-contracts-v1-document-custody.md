# NEROXA Contracts V1 — requisitos para emissão e custódia

Refs: #107, #108. Estado: proposta técnica, não autorizada para emissão real.

## Modelo de referência

NEROXA_Contrato_V1_Verde.docx, versão 1.0, aprovada visualmente; revisão jurídica pendente.
A prévia HTML é uma adaptação interna, não uma cópia exata da diagramação.
As cláusulas gerais 1–9 e condições Food 11.1–11.3 foram confrontadas com o Word.
O anexo comercial e a área de assinaturas foram adaptados para evidenciar pendências e não devem ser tratados como documento final.

## Campos que precisam de origem confiável

| Grupo      | Dados                                                                                                                 | Origem prevista                                       |
| ---------- | --------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| Partes     | Identificação civil/empresarial, CPF/CNPJ, endereço, e-mail, telefone, representantes e cargos quando aplicável       | Cadastro validado das partes, não valores fictícios   |
| Pedido     | Sistema, plano, unidade(s), endereço de acesso, responsável operacional                                               | Proposta aceita e escopo congelado                    |
| Valores    | Implantação, mensalidade, primeiro pagamento, adicionais discriminados                                                | Proposta aceita e condições comerciais registradas    |
| Calendário | Meio de pagamento, vencimentos, prazo de implantação                                                                  | Pedido comercial aprovado                             |
| Operação   | Recursos, limites, integrações, exclusões, domínio, custos externos, suporte, horário, backup, retenção e privacidade | Anexos A/B validados; nenhuma função futura presumida |
| Aceite     | Local/data, signatários, testemunhas quando utilizadas                                                                | Dados/evidências da assinatura efetiva                |

Não preencher campos desconhecidos com dados de demonstração; a minuta continuará marcada como interna. A identidade e o escopo não devem ser obtidos de consultas mutáveis no momento de conferir uma assinatura anterior.

## Separação das camadas

1. Rascunho: prévia revisável, sem efeito comercial. A função fingerprintDraftDocument identifica bytes UTF-8 HTML e vincula organização, contrato, proposta e versão. Não autentica o signatário e não constitui armazenamento imutável.
2. Emissão: futura operação autorizada no servidor, com aprovação jurídica do modelo, conferência dos campos obrigatórios, escopo e valores congelados, idempotência e revalidação transacional. Persistir os bytes exatos do artefato definitivo em armazenamento privado e calcular seu hash no servidor; hash do HTML de prévia não substitui hash do PDF final.
3. Assinaturas: vincular cada evidência de autoria, consentimento e horário confiável ao identificador e hash do mesmo artefato. Autorizar cada ator, expirar/revogar tokens, prevenir replay e alterações concorrentes. Não permitir sobrescrita após emissão; uma alteração exige nova versão e novo aceite.
4. Pagamento e ativação: estados e evidências distintos de assinatura; usar os gates já existentes e validar o vínculo da cobrança à proposta/contrato. Nenhum estado de assinatura, hash ou pagamento isolado libera produção.

## Critérios antes de integração

- Inventariar esquema, RLS, funções e transporte efetivamente instalados; revisar política de acesso por organização e escopo de atores. Não criar armazenamento público.
- Testar concorrência, isolamento, alterações de bytes, versões antigas, repetição, expiração, revogação, ausência de dados e divergências comerciais.
- Confirmar layout A4 em PDF real, leitura Android, fidelidade à identidade visual e conteúdo jurídico aprovado.
- Validar armazenamento append-only, retenção/eliminação conforme obrigações legais, auditoria e recuperação. Object.freeze no cliente não é controle de segurança persistente.
- Não executar SQL, alterar ACL, enviar link ao cliente, cobrar ou publicar nesta etapa.
- CI integral pendente: workflow existente dispara automaticamente somente para PRs/push em main. Usar dispatch manual autorizado da rotina de validação existente na branch candidata; não modificar o workflow para contornar gates.
