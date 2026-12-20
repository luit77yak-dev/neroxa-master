# Master · implantação dos quatro segmentos do NEROXA Services

**Candidata de revisão.** Não instala produto, não altera contrato, não dispara e-mail nem cobrança. Não foi aplicada a Supabase e não abre rotas. O Master continua sendo a autoridade comercial; o Services determina se a operação foi instalada; o Portal autentica o titular e confere seu vínculo.

## Implantação e abertura

| Estado | Master | Portal |
| --- | --- | --- |
| Aguardando | O job oficial de uma assinatura ativa fica em implantação | Ainda não oferece acesso |
| Enfileirado | Enviar ao Services cria um evento estável da instância | Continua fechado |
| Aguardando titular ou recibo | O dispatcher pode repetir o mesmo evento; não cria outra unidade | Continua fechado |
| Confirmado | O servidor confere recibo, leitura atual e titular antes de marcar `COMPLETED/ACTIVE` | Só oferece acesso depois de verificar identidade e vínculo próprio |
| Suspenso, expirado, divergente | Não reativa pelo controle legado | Novas aberturas bloqueadas |

A migração não classifica empresas pelo nome, slug do plano ou e-mail. O operador de banco de **homologação**, após aprovação da configuração, deve associar cada `system_id` canônico a um perfil de Services: `barber` (barbearia), `tattoo` (tatuagem), `auto` (mecânica) e `beauty` (beleza e estética). Os módulos do perfil são explícitos e a agenda é obrigatória. Esta revisão não calcula direitos distintos de vários planos que reutilizam o mesmo sistema: nesse caso, não habilitar o ID até definir a regra comercial por plano. Sem perfis cadastrados, o comportamento anterior dos produtos é mantido.

## Fronteiras de confiança

- A UI do Master usa apenas o ID do job para enviar à fila ou reenfileirar. Não envia organização, recibo, revisão ou direitos. Operadores seguem papéis existentes do Master; Financeiro pode ler a etapa, não despachar.
- A autoridade interna consulta `get_neroxa_services_dispatch(org, instância)` e aplica o `services.provision.v1` no Services. Deve vincular explicitamente o titular e depois consultar a instância real no Services, sem reaproveitar o conteúdo do evento como leitura. `confirm_neroxa_services_dispatch` valida event ID, organização, instância, revisão, módulos, status, domínio lógico/slug e segmento; exige titular operacional confirmado (`owner_ready`). Em falha sem recibo, a fila conserva evento e revisão. O novo job oficial de uma tentativa falha usa a mesma intenção antiga. Nunca entregar a credencial de servidor ao navegador.
- O Portal consulta `get_neroxa_services_release(org, instância)` somente após o vínculo explícito entre identidade/membro, cliente do Portal e organização/instância do Master. Mesmo um resultado `ready` não dá permissão de titular e não substitui uma leitura do Services para checar a revisão vigente e a revogação. A ativação e a confirmação ocorrem no mesmo commit do Master; não há transação atômica entre os três apps.
- A candidata cobre primeira implantação (revisão 1). Suspensão ou fim do vínculo comercial fecha novas aberturas pelo Master. Suspender operações já abertas, revogar sessões e reabrir exigem testes do coordenador de ciclo de vida Services com uma nova revisão; controles legados não fingem reativação. Não trocar DNS, divulgar página, enviar convite ou ativar em produção com base só nesta prova.

## Ensaio reproduzível

Com Node 24, Git e PGlite já instalados para revisão, execute na raiz do Master:

```sh
node scripts/review/verify-services-master-gate.mjs
node --test scripts/review/services-dispatch.test.mjs
```

Caso a dependência tenha sido instalada fora da cópia de revisão, `NEROXA_TEST_PGLITE` pode apontar para seu módulo **local** e `NEROXA_TEST_MASTER_BASE` para a pasta das seis migrations do Master originais em `d3b62c34a3146a6c645aafbb5695c098d29985b9`. O teste verifica os blobs do Git antes de usar esses SQLs. A base é criada do zero em memória, com esquema de fixture mínimo e papéis/assinaturas fictícios. Não usa o Supabase existente nem valida o RLS/Auth hospedado.

O conjunto foi pensado para comprovar quatro segmentos mais Food legado, idempotência, perda de recibo, autorização de quem confirma e divergência de estado. A rotina exportável `scripts/review/master-services-fixture.mjs` permite repetir o ensaio junto ao Services sem usar credenciais ou dados reais. O orquestrador TypeScript é server-only, sem rota, agenda, autenticação externa ou transporte até ser instalado por uma configuração de homologação.

Antes de homologar remotamente: construir a branch completa do Master, testar a mesma entrada no navegador com o Supabase/Worker **privados de QA**, conferir RLS/papéis instalados, registrar vínculo de titular ali e provar a travessia de sessão em HTTPS com os quatro perfis. Confirmar que nenhum host é público e que logs/rollback não contêm dados reais. Produção permanece separada.
