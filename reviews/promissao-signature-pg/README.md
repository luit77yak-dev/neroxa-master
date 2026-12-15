# Promissão — composição focada das assinaturas

HOLD. Base: CI aprovado do PR #121. Não instalar em produção.

A candidata reutiliza o fixture de rascunho do PR #119 e as definições reais de 14 funções recuperadas somente por leitura do catálogo (fingerprints conferidos). Não contém dados das partes. O SQL de revisão termina em ROLLBACK e exige a preimagem composta exata. Adiciona autorizações privadas por etapa, cinco funções estreitas sem EXECUTE, guardas de transição por linha inteira e vínculo de sessão/janela ao RPC nativo de registro. A alteração da tabela de autorizações nativa falha se houver registros históricos; não apaga nem converte aprovações existentes.

O workflow cria PostgreSQL 17.11 sem rede, instala apenas no container descartável e ensaia rascunho, registro, emissão, assinaturas sequenciais, replays, identidades, MFA, sessão, revogação, payload e impedimentos de ativação. Verifica estados e auditoria. Os dados, grants e perfis são exclusivamente sintéticos. Nenhum acesso real ao portal ou emissão real.

Limites: fixture focal, não dump integral da produção. A proposta aceita é a fixture existente; a consulta/aceite anterior não é reexecutada. Não cobre concorrência em múltiplas conexões, todos os triggers de produção, permissões PostgREST reais, nem autorização final do instrumento. Após PASS, exigir restauração isolada integral e validação do navegador/handlers/allowlist, revisão independente e autorização específica. O adaptador do PR #121 ainda não está ligado ao runtime. Não ativar qualquer gate comercial por resultado de CI.

Implantação R$ 149,90 na entrega; mensalidade R$ 99,90 após aceite operacional expresso. Assinatura bilateral não cria assinatura comercial, instância ou cobrança.
