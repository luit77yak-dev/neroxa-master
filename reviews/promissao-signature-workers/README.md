# Assinatura — runtime Workers focal, HOLD

Base PR #124, navegador aprovado no run 49642860219. Sem alteração no app ou SQL. A prova usa Miniflare já fixado na revisão anterior, build exato e PostgreSQL 17.11 descartável em loopback. O SQL previamente aprovado é usado como preparação de dados sintéticos assinados, não como nova homologação independente.

Duas provas separadas: Worker compilado verifica fechamento por padrão, ingresso SSR limitado ao contrato exato, bloqueio de parâmetros extras e origem incorreta, cabeçalhos privados; probe compilado separado utiliza os bindings e driver reais, dois logins PostgreSQL descartáveis, claims sintéticas, isolamento de AsyncLocalStorage em paralelo, ACL cruzada, sessão errada, ausência de binding e leitura do mesmo instrumento assinado. O probe injeta o formato de metadata Nitro: não prova que o Nitro real popula esse formato. O endpoint fixado é sintético: não prova mapeamento dos IDs gerados do serverFn. O digest é evidência do build local, não autorização para upload. Nenhuma credencial real, operação remota, alteração produtiva ou ativação.

Pendências após eventual PASS: identificar e conferir os IDs reais do manifesto do artefato a liberar; integração SSR/HTTP autenticada com Supabase e Hyperdrive em ambiente integralmente isolado; restauração integral, concorrência, aprovação independente, instrumento definitivo e autorizações de produção. Não confundir o PASS focal com GO comercial.

Atualização 15/12: o build gera compatibility_date 2026-12-15; Miniflare 4 antigo suporta apenas 2026-08-06. O laboratório fixa Miniflare 5.20261208.1 (workerd 1.20261208.1), com data local máxima 2026-12-08. Se a data gerada for posterior, registra EXACT_RUNTIME_DATE_BLOCKED e executa somente a prova focal com a data suportada. Não modifica wrangler.json, código ou configuração produtiva. Um PASS focal não encerra o bloqueio de paridade exata.

Correção da configuração v5: usa convertV4MiniflareOptions, a migração fornecida pelo pacote, e lista explícita de módulos ES, com o arquivo de entrada em primeiro lugar. Mantém o bloqueio de rede externa e a distinção entre prova focal e paridade exata.
