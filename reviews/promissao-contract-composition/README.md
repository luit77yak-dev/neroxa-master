# Promissão — revisão contratual após Proposal Only

**Produção HOLD. Liberação comercial NO_GO.** Candidata para instalação fechada,
classe C/D pela política V2. A PR #112 aprovou administrativamente o Master
`f42e516c21ff9f868baa1d7dd8798e31eaf3a777`. A decisão não autoriza esta candidata.
A V2 está em `f8b05addffe705c7514029d319ad8cb779e18350`.

## Composição e ordem

| Etapa  | Unidade                                                         | Resultado desta revisão                                                                                                                                                                                                                                     |
| ------ | --------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| G3     | Proposal Only `d0032e7f13fc3b458a4e54d295d47f1d307d376c`        | Preservada. R5 real aprovou paridade, instalação fechada e reversão no clone.                                                                                                                                                                               |
| G4     | PROD R2 `cd1bcc9c57aeaa4c28b2fdf51c270bb59daf6975`              | Preservada. Os 10 controles da fixture permanecem válidos para seus bytes. G3 e G4 conservam as condições específicas dos registros originais.                                                                                                              |
| G5/G6  | Master desta candidata                                          | Build exato exercitado em workerd local, com Auth simulada e PostgreSQL descartável. Cloudflare Access, Hyperdrive gerenciado, Auth real e recuperação real seguem pendentes de autorização e qualificação.                                                 |
| G7     | Proposta da Promissão                                           | A criação, o envio, a recuperação do titular e a entrega ao Anderson continuam dependendo de autorização própria e da validação hospedada. O aceite da proposta registra uma decisão comercial.                                                             |
| G8a    | `install.closed.sql` desta pasta                                | Instala a conferência dos termos aceitos como unidade separada. A tabela de autorizações fica vazia e o runtime fica sem acesso à unidade. O SQL preserva os bloqueios de contratos, assinaturas eletrônicas, vínculos recorrentes, instâncias e cobranças. |
| G8b/G9 | Instrumento, assinatura bilateral, entrega e aceite operacional | BLOCKED. Requer instrumento definitivo revisado, composição própria de escrita e acesso do titular, identidade das partes, versão, digest do instrumento, emissão e assinaturas explícitas. Cobrança e provisionamento exigem etapas próprias.              |

O painel comercial usa o transporte privado de operador já existente. A consulta
tem uma chamada SQL parametrizada e um único recibo. O servidor exige AAL2,
origem do Master e os UUIDs esperados. O banco confere a sessão, o papel ativo do
operador, a janela revogável, a organização, o proprietário confirmado e a
igualdade com a decisão registrada. O SHA-256 é calculado sobre o JSONB textual
do documento aceito, com configuração de fuso UTC. Sua finalidade é vincular a
revisão à versão aceita. A assinatura futura requer um hash próprio para os
bytes do instrumento jurídico.

Os termos são **R$ 149,90 de implantação na entrega documentada** e
**R$ 99,90 mensais após aceite operacional expresso**, com os 11 módulos da
proposta original. A conferência usa bloqueios de linha para leitura consistente.
Ela não grava contrato, documento jurídico, aceite operacional, assinatura,
instância ou cobrança. O caso positivo usa autenticação e permissões de
laboratório. A reversão do delta recusa qualquer lease, inclusive revogado.

## Evidência alternativa R5

| Evidência                                   | Resultado e limite                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R5 real `49205385901`, recibo `16714603131` | Resultado histórico `BLOCKED_LEGACY_COVERAGE`. Zero elegíveis antes, durante e depois. V2 trata disponibilidade de amostra como **N/A**. Paridade final e pós-reversão 0/0 para globals, privilégios e catálogo. Instalação e reversão concluídas. Outras escritas ficaram `NOT_MEASURED_ON_THIS_RESTORE`.                                                                                                                         |
| R5 sintético `49203712291`                  | Leitura e resposta dos três planos legados. Usado com o testemunho de paridade do R5 real.                                                                                                                                                                                                                                                                                                                                         |
| ZIP original de d0032e7                     | O ensaio diferencial PG17.11 cobre proposta, emissão e consumo do link tradicional, aceite, assinatura pelo provedor, checkout, ativação e provisionamento Food com cobrança interna simulada. O teste modela a passagem da assinatura tradicional do cliente no banco. O caminho tradicional de assinatura pelo link foi preservado na função alterada e seu ramo foi revisado no SQL. Nenhum provedor de pagamento foi acionado. |
| Ensaio focal desta candidata                | As três famílias emitiram capacidade, leram proposta, rejeitaram, leram o estado REJECTED e bloquearam reuso para alterar a decisão. O delta fechado acrescenta um schema isolado e mantém intactas as rotinas legadas.                                                                                                                                                                                                            |

A combinação sustenta a análise técnica alternativa V2 para **instalação
fechada de Proposal Only**, sujeita à decisão de risco residual e aos requisitos
de cada artefato. A indisponibilidade da amostra real permanece registrada.
O risco aceito nessa decisão, se autorizada, se limita ao comportamento legado
que pode depender de contextos de runtime que as fixtures representaram
parcialmente. Confira os grants, RLS, triggers, plano e preimagens antes da
janela. Pause se houver operação legada bloqueada, erro de autorização ou
divergência na conferência. Não repita R5 apenas para procurar a mesma amostra.

## Procedimento fechado

1. Registre a classe C/D, commit e todos os hashes, janela, ambiente,
   responsável, evidências, risco residual, condições de parada e reversão.
   Satisfaça a revisão humana independente quando o registro congelado, a
   proteção vigente ou outra obrigação exigir. A aprovação administrativa da
   PR #112 e esta análise técnica têm escopo próprio.
2. Reaproveite o backup cifrado existente e o preflight G2. Confirme que o
   ponto de recuperação cobre a janela, que o backup foi recuperado e que
   há janela de retorno. No executor autorizado, fixe o endpoint direto, CA,
   hostname com TLS verify-full, login, banco, PostgreSQL, hashes, preimagens,
   ACLs, RLS, dependências e quiescência. Pare diante de divergência.
3. Em uma primeira instalação, aplique a base e depois PROD R2, em unidades
   separadas, com leitura entre etapas. Se já estiverem instaladas, confira o
   catálogo equivalente e os selos. Deixe as permissões e leases aprovados
   para essas etapas nos estados previstos em seus registros.
4. Confirme o plano inativo e as três cercas Proposal Only. Confirme que
   não há lease R2 com janela atual ou futura sem revogação. Aplique
   `install.closed.sql` em uma única sessão com `psql -X -v ON_ERROR_STOP=1`,
   somente com autorização que cite o hash exato. O SQL serializa com a base
   e o R2, verifica corpos e configurações de rotinas, aplica o delta e checa
   ACLs efetivas e diretas antes do commit. Consulte o catálogo em nova
   sessão. Verifique schema e owner, RLS, lease vazio, ACLs somente do
   proprietário, ausência de execução para os dois transportes e Dispatcher
   genérico inacessível. O gate de runtime fica desligado.
5. Em falha de lock, erro de infraestrutura ou commit ambíguo, leia o estado
   efetivo antes de qualquer nova tentativa. Não faça retry automático.
6. Para reversão de instalação sem uso, feche o runtime, confira ausência de
   autorizações e de dependências novas e execute `reverse.closed.sql`.
   A reversão usa o mesmo lock e `RESTRICT` em todas as remoções. Compare
   catálogo, ACLs e objetos. Em composição sem uso, reveja os critérios
   próprios e siga a ordem **delta, PROD R2, base**. Diante de histórico
   ou desvio, revogue a janela, preserve os registros e prepare correção
   à frente.

## Próxima autorização de consulta

A consulta contratual só segue após G7 e depois da decisão expressa do titular.
Sua autorização própria deve identificar ambiente, proposta, organização,
titular, operador AAL2, sessão, início, expiração e revogação. Em instalação
fechada, `NEROXA_PROMISSAO_CONTRACT_REVIEW_ENABLED` fica ausente ou falso.
A futura abertura precisa atrelar
`NEROXA_PROMISSAO_CONTRACT_REVIEW_PROPOSAL_ID` e
`NEROXA_PROMISSAO_CONTRACT_REVIEW_CLIENT_ID` a essa autorização e homologar a
janela usando exclusivamente o transporte de operador existente. A liberação do
grant mínimo e do lease requer a própria revisão. Os scripts
`synthetic-*.sql` são dados de laboratório com guardas locais e ficam fora do
procedimento produtivo.

A etapa seguinte deve compor `register_instrument`, `issue_contract`,
`customer_sign` e `provider_sign` com preparação vinculada ao hash da proposta,
um documento jurídico revisado e um canal de assinatura explícito. As rotinas
existentes de preparação fechada, qualificação e aceite operacional ficam
reservadas às respectivas autorizações. A implantação financeira na entrega e
a mensalidade após aceite são liberações separadas.
