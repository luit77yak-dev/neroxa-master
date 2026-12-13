# NEROXA Proposal Only — candidata fechada

Base histórica preservada. O gerador aceita somente o artefato auditado `16689522240` do commit `b096951dab0658129fd77ab9c65f29cb82eebee7`. A integração Master parte de `dce0442c3a27b70fe8d8e025cca262de7f7ca042`. Os valores da Promissão continuam em R$ 149,90 na entrega e R$ 99,90 após aceite operacional expresso. A decisão da proposta não dispara cobrança.

## Geração e ensaio

`python3 reviews/proposal-only-closed/package.py <zip-auditado> <diretório>` gera `install.closed.sql`, `reverse.closed.sql` e o manifesto. Os SQLs gerados já contêm sua própria fronteira de transação. O gerador não se conecta a bancos.

`reviews/proposal-only-closed/rehearse.sh <zip-auditado> <diretório>` executa somente no container PostgreSQL 17.11 criado pelo script com rede desabilitada. Usa fixture sanitizada, funções legadas capturadas e políticas representativas. O ensaio cobre os caminhos e papéis descritos nos arquivos de teste. A preparação da assinatura do consumidor é simulada na fixture. A assinatura do provedor usa sua função oficial. O provisionamento verifica a criação de instância em PROVISIONING pelo caminho esperado, sem ativar loja ou executar serviço externo.

## Janela de instalação futura

A instalação precisa de aprovação independente para o hash da nova candidata, backup recente com restauração verificada e comparação do catálogo no backup representativo. Antes da janela, verificar novamente papéis, permissões efetivas, triggers nativos, dependências e as pré-imagens. Reservar uma janela sem migrações concorrentes. A unidade pega advisory lock transacional e locks de tabela que podem bloquear os fluxos tradicionais até o commit. Um timeout aborta a transação. Em caso de resposta ambígua do cliente, consultar o estado real antes de repetir.

A reversão compara a instalação com o catálogo capturado na mesma transação do install. Compara owner, ACL, configuração, definição, estado de triggers e dependências das funções abrangidas. Preserva história por recusa transacional e usa `RESTRICT`. Após uso, pausar o transporte e preservar os registros em uma correção à frente. A limpeza de histórico comercial fica fora desse procedimento.

## Superfície externa do proprietário

Host candidato `propostas.neroxa.ia.br`. O Master administrativo continua no host e nas políticas Access atuais. A fronteira HTTP do host candidato começa desabilitada por padrão. Aceita somente a página da proposta com UUID, a recuperação com UUID e o POST de mesma origem para o ID exato do server function identificado no build. O handler recusa qualquer ação desse host além de consultar e decidir a proposta. Os links tradicionais e a recuperação administrativa continuam usando o host do Master. O reset da proposta retorna para o host dedicado.

Para montar o ambiente isolado futuro, gerar um Worker para esse host com a fronteira antes do roteador. Configurar apenas a rota do host candidato e os assets necessários às duas páginas. Fixar `NEROXA_OWNER_PROPOSAL_ACTION_PATH` ao ID da função no build em uso e usar `NEROXA_OWNER_PROPOSAL_ENABLED` somente em ambiente autorizado. Manter previews e workers.dev desativados. A allowlist Auth deve admitir o callback exato do host dedicado sem retirar as entradas administrativas. O cliente externo precisa ter vínculo OWNER ativo com a organização e nenhuma função da plataforma. O código valida a sessão Auth e o SQL confere o titular exato antes de ler ou registrar a decisão.

A fronteira HTTP e os testes de unidade não qualificam a entrega de e-mail, o ciclo real de recuperação ou o transporte privilegiado. Antes de habilitar a superfície, validar no ambiente isolado a recuperação válida, expirada, reutilizada e recarregada, conta errada, isolamento entre organizações, tentativa de acessar o Master e política de origens. Qualificar o transporte com a Data API fechada, por um caminho autenticado de menor privilégio, antes de qualquer concessão produtiva. O artefato fechado não concede execução ao runtime, não habilita o proprietário e não autoriza DNS, Access, e-mail, deploy ou operação comercial.
