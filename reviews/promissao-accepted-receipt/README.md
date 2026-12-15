# Consulta após a decisão — HOLD

Reabre somente a consulta autenticada da proposta decidida, vinculada ao
mesmo proprietário, decisão, documento e autorização vigente. Não altera
o aceite, nem a decisão idempotente existente, assinatura, cobrança ou
provisionamento. A proposta pendente continua retornando o documento
original. Uma proposta decidida retorna um envelope explícito com o
documento imutável e a data UTC. A interface não apresenta botões de decisão
para esse envelope.

A produção atual usa política de sessão V2; esta candidata reconcilia o
código-fonte com ela, preservando a exigência de sessão válida. A política
não admite outro proprietário e o banco continua validando a sessão.

Antes de publicar: testar SQL em fixture PostgreSQL, incluindo negação
de outro proprietário, ausência de decisão e divergência; executar CI
TypeScript e browser; compor o artefato a partir da versão visual ativa
com os mesmos controles e ativos, verificar hashes, autorizar a nova
versão. O SQL encerra com ROLLBACK. Não executar sozinho: o portal atual
não entende o novo envelope. Nenhuma extensão da janela de acesso foi
autorizada por esta alteração.
