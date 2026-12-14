# Promissão — contrato, treinamento, aceite e conversão

**Produção em HOLD.** Delta da PR #113, commit base
`c4189603d03b5b8d384b4f49506938253481d49f`. O procedimento prepara uma instalação
fechada sob a política V2. As liberações seguintes são decisões próprias.

## Estado das três frentes

| Etapa | Implementado e ensaiado | Pendente |
| --- | --- | --- |
| Emissão e documento | O operador emite a partir do arquivo UTF-8 definitivo e do hash previamente autorizados. O banco confere a decisão do proprietário, organização, proposta exata, versão, 11 módulos, valores e identidade do prestador. Registra o arquivo e emite o pacote em uma única transação. A apresentação e exportação reutilizam o modelo verde. | Instrumento da Promissão com identificação, representação, cláusulas e anexos completos e aprovados em canal privado. A minuta existente continua fora da emissão. |
| Bilateral | Portal do titular e Master usam os logins privados distintos. AAL2, sessão, autorização por ação, identidade das partes, versão e pacote exato são obrigatórios. As duas assinaturas gravam o usuário e o horário, com auditoria e reapresentação sem duplicidade. Há recuperação com destino interno vinculado ao contrato. | Validar Cloudflare Access, Hyperdrive gerenciado, Auth real, allowlist e recuperação hospedada. Registrar o consentimento real de cada parte no documento definitivo. |
| Preparação e aceite | Cria a reserva e a instância Food vinculada em `PROVISIONING`. Preserva o escopo negociado no manifesto, armazena uma configuração fechada revisável e usa o treinamento Food isolado para o titular autorizado. Relatório e aceite são vinculados ao instrumento e à instância. | Aplicar a configuração ao Food hospedado por uma composição nativa homologada. A configuração registrada aqui é um rascunho fechado. Domínio, rota comercial, job e membro nativo seguem protegidos e exigem integração e autorização próprias. O painel consulta a prontidão pelos requisitos nativos existentes. |
| Conversão | Exige entrega documentada, aceite operacional expresso, relatório qualificado, assinatura bilateral e autorização exata. Invoca o caminho oficial e vincula a instância uma vez. O ensaio produziu assinatura **TRIAL** e lançamento interno **PENDING** de R$ 99,90. | Validação do ciclo financeiro e da admissão comercial real. A cobrança externa, a ativação nativa e a abertura do Food ficam em HOLD. |

A implantação é de **R$ 149,90 na entrega documentada**, em etapa financeira
separada. A mensalidade é de **R$ 99,90 somente após aceite operacional expresso**.
A emissão, a assinatura e o treinamento não criam boleto, Pix ou cobrança.

## Instalação fechada

1. Fixar os hashes da candidata, do Master compilado, de Proposal Only, do
   PROD R2 e de c418960. Confirmar o registro V2, as autorizações para essa
   janela e as exigências específicas dos artefatos predecessores. Preservar
   as evidências do R5 e seu resultado histórico.
2. Confirmar o ponto de recuperação, identidade do banco PostgreSQL 17.11,
   TLS verify-full com a CA aprovada, catálogo, ACLs, RLS, funções, triggers
   e isolamento dos dois logins. Conferir os selos dos predecessores e
   encerrar as janelas anteriores. Usar janela quiescente e parar em drift,
   falha de lock ou resposta ambígua. Em resultado ambíguo, ler o catálogo
   e os recibos antes de qualquer retry.
3. Em laboratório ou na janela fechada autorizada, o operador usa
   `compose.py` com o arquivo original `install.closed.sql` de Proposal Only.
   A entrada é conferida por SHA-256. O pacote fornece os dois SQLs já
   compostos. Aplicar `install.closed.sql` em uma sessão com
   `psql -X -v ON_ERROR_STOP=1`. O delta serializa com os predecessores,
   verifica preimagens e preserva os triggers. As exceções dos três guardas
   são limitadas ao contrato, à operação, ao estado e ao login dedicado.
4. Em nova sessão, verificar três tabelas de controle vazias, RLS ativo,
   nenhum acesso dos logins de runtime ao novo schema, plano personalizado
   inativo e cerca de membros, jobs e domínio preservada. O Master
   permanece com `NEROXA_PROMISSAO_DELIVERY_ENABLED` e
   `NEROXA_PROMISSAO_DELIVERY_OWNER_ENABLED` desligados.
5. Para retorno sem uso, confirmar as preimagens e revogar acessos ainda
   vigentes. Aplicar `reverse.unused.sql` com o mesmo executor e comparar
   o catálogo. O SQL restaura os corpos exatos dos três guardas e usa
   `RESTRICT`. Com caso, lease, aprovação ou configuração registrados,
   a reversão para. Fechar o transporte, preservar documentos e trilha de
   auditoria e revisar um reparo à frente.

## Autorizações posteriores

1. **Emissão.** Conferir decisão do titular sobre a proposta e cadastrar um
   caso privado com UUIDs de contrato, proposta, organização e partes, hashes
   exatos dos termos aceitos e do instrumento, nomes, função do prestador,
   referência de revisão e prazo de assinatura. Após homologação hospedada,
   vincular configuração de runtime ao UUID autorizado. Conceder apenas
   `USAGE` no schema e `EXECUTE` no wrapper `staff` ao login do operador
   quando explicitamente autorizados. A janela de emissão prende a ação ao
   usuário, à sessão AAL2 e à hora de expiração. O operador confere os termos
   no Master e entrega o arquivo e o hash pelo painel.
2. **Assinaturas.** A autorização do titular usa o wrapper `owner` com
   seu login dedicado. Fixar a rota compilada
   `NEROXA_PROMISSAO_DELIVERY_ACTION_PATH` do Worker exato. Somente o host
   do proprietário recebe os caminhos de instrumento, recuperação, treinamento
   e aceite, vinculados ao UUID autorizado. O estado `SIGNED` exige dois
   usuários e os mesmos bytes. Janela de consulta e janela de assinatura têm
   ações distintas. Validar recuperação, expiração, revogação, troca de
   usuário e isolamento entre organizações. Em falha ambígua, consultar o
   documento antes de reenviar a mesma manifestação.
3. **Treinamento e qualificação.** Usar o painel para preparar a instância e
   registrar a configuração de endereço, retirada, fuso e horários via
   schema original do Food fechado. O manifesto mantém exatamente os
   módulos contratados. Abrir treinamento somente para o titular signatário,
   com prazo curto. Usar as superfícies existentes do laboratório Food.
   Encerrar o treinamento antes de disponibilizar o aceite. Registrar a
   configuração, o relatório e as evidências de isolamento, sessões, escopo,
   persistência, dispositivos, fronteira de pagamento e treinamento. O
   revisor precisa satisfazer as exigências do candidato e a segregação do
   registro de qualificação. Contas da mesma pessoa não constituem revisão
   independente.
4. **Aceite e conversão.** Depois da entrega documentada, o titular confere
   o relatório e registra o aceite expressamente. O registro privado
   `provisioning_approvals` deve vincular o contrato à instância, instrumento,
   configuração, evidência e referência de entrega, com janela revogável.
   A conversão exige confirmação do operador em janela própria e faz a
   vinculação uma única vez. O financeiro existente usa o dia do aceite em
   São Paulo. Se a janela passar desse dia, o procedimento para e exige
   conciliação antes de nova tentativa. A implantação continua separada do
   lançamento mensal.
5. **Admissão comercial.** Usar a conferência de prontidão já integrada ao
   painel. Fechar as lacunas em job, domínio, membro, configuração efetiva e
   assinatura ativa, com prova de prontidão estrutural e do isolamento do
   Food. A proteção do plano segue vigente. Qualificar uma admissão nativa
   limitada ao vínculo exato e obter decisão própria de abertura.

## Reprodução dos ensaios

- Usar PostgreSQL 17.11 descartável com as unidades anteriores exatas e a
  fixture sintética aceita via PROD R2. O script `synthetic.test.sql` exige
  a porta local de laboratório, marcador da fixture e uma decisão aceita.
  Executá-lo com `psql -X -v ON_ERROR_STOP=1`. Por padrão, todas as escritas
  voltam com `ROLLBACK`.
- O teste integrado cobriu emissão repetida, hash divergente, AAL1, troca de
  canal, pacote alterado, duas assinaturas idempotentes, bloqueio de preparo
  antes das assinaturas, configuração, treinamento, revisão separada,
  bloqueio de conversão sem aceite, aceite, conversão idempotente e
  pré-verificação fechada da admissão. A reversão sem uso e a recusa após
  uso foram ensaiadas separadamente.
- O ensaio diferencial legado é pertinente, pois o delta altera guardas
  que atendem tabelas compartilhadas. A fixture existente passou sobre a
  composição, sem repetição do R5.
- `runtime.synthetic.mjs` usa o Worker compilado sem instrumentação, dois
  bindings locais distintos e Auth simulado. O testemunho de execução é
  sintético. O ensaio verificou o documento idêntico sob leituras concorrentes
  de titular e operador e os bloqueios de canal, origem, sessão, AAL e Master.
