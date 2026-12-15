# Rascunho contratual — Promissão (HOLD)

Nova etapa, distinta da proposta. A função oficial issue_contract exige um
rascunho e um instrumento registrado; o plano negociado está inativo de
propósito, e dois guards impedem a inserção do contrato. A candidata não ativa
o plano nem remove triggers: permite somente INSERT de um rascunho exato,
com aceite do proprietário, autorização privada específica, documento
idêntico, operador real com MFA e sessão fixa. O ID aprovado e o índice
único por proposta tornam a recuperação idempotente. Nenhuma autorização
real ou grant de runtime está incluído. ROLLBACK por padrão.

Preimages observadas na produção: later fence
f6b33b037c271625689eb3e58a2f2e32; scope guard
a5d30c17cde2540fbe20b822e655993c. Não substituir se divergirem.
O ensaio PostgreSQL 17.11 deve utilizar as duas preimages exatas, dados
sintéticos e o papel de transporte em uma sessão real do laboratório.
Não usar credenciais, dados de clientes ou claims fabricadas em produção.

## Critérios do próximo ensaio (pendentes)

- Sem aprovação, revogada, expirada, proposta não aceita, documento divergente,
  organização errada, sessão diferente, AAL1, ator não administrativo, sessão
  revogada: todos negados.
- Com aprovação específica e aceite correspondente: um único DRAFT/NOT_SENT,
  valores e módulos idênticos; replay retorna o mesmo ID e um único evento.
- Tentativas de update/delete, envio para assinatura, criação de assinatura,
  instância, cobrança e ativação do plano continuam bloqueadas.
- Confirmar preservação de grants, metadados, RLS e caminhos legados.
- Revisar o transporte privado e a validação de JWT antes de qualquer grant.
- Não confundir teste de código com execução real; autorização e instrumento
  jurídico integral, identificação das partes e revisão permanecem pendentes.
