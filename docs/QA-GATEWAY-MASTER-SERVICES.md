# Gateway de liberação do Master · NEROXA Services QA

**Revisão sem publicação.** O ponto server-only `createMasterReleaseGateway` não é importado pela aplicação padrão do Master e não escuta uma porta. Um runtime de homologação explicitamente aprovado o monta apenas no caminho HTTPS fixo `POST /v1/services/release`, atrás de ingresso privado entre serviços. Não apontar para o Master comercial e não escrever no Supabase existente.

## Contrato implementado

- Credencial de transporte Bearer **dedicada** ao consumidor Services de QA. Não é a chave do banco e não entra no navegador. Opt-in `private-review-v1`, origem HTTPS QA fixa e lista de pares `organization_id + instance_id` de teste são obrigatórios. Navegação de navegador com Origin, requisição sem credencial/caminho/método correto e corpo inválido não alcançam o banco. Erros não contêm contexto interno.
- Corpo JSON: somente `organization_id` e `instance_id` canônicos. A lista de teste é aplicada antes da leitura do banco. O lookup só executa `public.get_neroxa_services_release(uuid,uuid)` com parâmetros. Proibir log de corpo/Bearer, CORS público, domínios comerciais ou proxy que aceite host encaminhado sem validação. Exigir limites e timeout no ingresso e na conexão do banco.
- HTTP 200 permite `{ready:false,receipt_pending:boolean}` ou, após confirmação, `{ready:true,receipt_pending:false,organization_id,instance_id,event_id,revision,segment}`. Segmento é `barber`, `tattoo`, `auto` ou `beauty`. Sem cache. Não devolve membro, permissões, e-mail, segredo ou dados do cliente. Validação de sessão e vínculo do Portal e leitura da revisão atual no Services continuam obrigatórias.
- Use identidade de banco **exclusiva de leitura** em QA: sem poderes administrativos/owner/BYPASSRLS, sem acesso a tabelas e sem participação em `service_role`; conceder somente USAGE no schema, EXECUTE na assinatura exata do RPC e privilégios mínimos de conexão ao banco aprovado. No laboratório o ensaio concede esse recorte a uma role fictícia descartável. Produção não deve reutilizar credenciais da bancada.

## O que precisa existir no banco privado novo

A `neroxa-homologacao` inspecionada não tem a base do Master; não é elegível no estado atual. Também não usar o Hub/comercial. O manifesto somente de catálogo `scripts/review/services-master-qa-baseline-preflight.sql` separa dependências do Master dos objetos da candidata. Ele não conecta a um banco, não instala objetos e não lê registros comerciais por conta própria.

1. Obter a **origem oficial de esquema somente** do Master na revisão aprovada, a partir de artefato protegido já autorizado, ou das migrations de bootstrap da origem oficial. Validar autoria, versão PostgreSQL, owner, privilégios, extensões, helpers Auth/RLS e a matriz de autorizações contra a mesma revisão. Não copiar registros, usuários, credenciais nem importar backup bruto da operação para QA.
2. A primeira migration disponível em `main` (`20261003000000_create_support_center.sql`) já depende de tabelas `neroxa_organizations`, `auth.users` e helpers `neroxa_is_platform_member`/`neroxa_has_platform_role`. A cadeia Git, sem a pré-imagem oficial, **não é um bootstrap de banco vazio**. A fixture PGlite não substitui o baseline real de Auth/RLS.
3. As revisões originais que a prova serial local aplica são `20261003233000`, `20261003234000`, `20261004120000`, `20261004120500`, `20261004140000` e `20261007090000`. Elas atualizam fluxo de job/instância no recorte; não substituem a ordem completa de migrations do Master em QA. Se o baseline oficial já as incorpora, não reaplicar cegamente. Confirme matriz de autorização e função `is_neroxa_staff` existente, sem reescrevê-la.
4. Só depois de baseline oficial, papéis e ambiente de QA conferidos, aplicar a migration candidata do Services. Nenhum perfil é criado por padrão. Semear somente organizações/planos/assinaturas **fictícios**, sem cobrança ou e-mail; projetar vínculos de teste distintos. Configurar o leitor do gateway e credencial independente no armazenamento autorizado. Validar primeiro que o acesso sem credencial ou fora do recorte não consulta a base; depois fechar o teste de ponta a ponta nos quatro segmentos.

## Testes

```sh
node --test scripts/review/services-release-gateway.test.mjs
```

Para incorporar a prova do RPC original e a migration candidata, forneça `NEROXA_TEST_PGLITE` como uma referência ao módulo PGlite instalado **localmente**. A fixture do Master verifica os hashes das migrations base no próprio checkout. O teste usa banco em memória, um papel de leitura fictício, quatro IDs novos e clientes fictícios; não acessa Supabase, Cloudflare ou DNS. O mecanismo HTTP do gateway é exercitado por Request/Response sem publicar porta. HTTPS, conexão PostgreSQL em rede e identidade viva ainda precisam de validação no ambiente privado.
