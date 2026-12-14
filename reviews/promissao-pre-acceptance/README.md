# Promissão: pré-aceite e início da mensalidade (revisão)

**HOLD — não é migração, autorização de publicação, contrato ou cobrança real.**

## Modelo

- Reserva vinculada à proposta aceita e ao contrato bilateralmente assinado, com escopo e condições imutáveis, domínio dedicado proposto e validade técnica limitada.
- Preparação do ambiente: reserva não cria assinatura, instância pública, domínio, fatura ou entitlement. A associação a um ambiente efetivamente preparado e protegido será implementada após revisão da arquitetura de pré-aceite.
- Operador NEROXA autorizado registra a evidência de prontidão. O cliente OWNER autenticado confirma explicitamente a mesma versão do contrato e a mesma evidência; ninguém da plataforma pode aceitar por ele.
- Início da cobrança: somente depois do aceite, por operação privada atômica. Usa a função oficial de ativação, preserva TRIAL e PENDING, não registra pagamento. Replay retorna o mesmo identificador.
- O ciclo inicial usa a data do aceite em America/Sao_Paulo. Se a ativação ocorrer em outro dia, o ensaio bloqueia em vez de inventar vencimento. A política de reconciliação precisa ser definida.
- Revogação ou expiração da reserva impede início da cobrança. Limite técnico de 14 dias é proposta de segurança, não condição contratual.

## Limites e próximos passos

O fluxo ainda não é um provisionador de instâncias Food reais. O gate dedicado Food exige assinatura ACTIVE. Precisamos de uma fase explícita e isolada de homologação, com autorização própria, sem abrir pedidos reais ou ampliar a autorização legada. A reserva apenas prepara esse fluxo.

A proposta comercial efetiva, o plano Personalizado e as colunas de escopo versionado ainda precisam ser instalados por mudanças revisadas e aprovadas. O backend de transporte autenticado deve validar assinatura JWT e vincular a sessão/ator a operações fixas; as funções deste ensaio não recebem grants de browser. O digest apresentado por um operador não substitui a prova real de instalação/aceite. Revisar as transações de ativação, lock ordering, ACL, RLS, renovação e integração do Master antes de qualquer instalação.

O guard de inserção contempla o slug Personalizado, inexistente no ambiente real na consulta anterior. Não é uma regra geral pronta para outros clientes: a reserva usa domínio fixo da Promissão. Preservar planos públicos e demais clientes. Não instalar os triggers enquanto esse escopo e o caminho de administração não estiverem aprovados.

Valores 149,90 / 99,90 e as identidades no fixture são dados sintéticos de teste das condições discutidas, não cobrança ou assinatura. A implantação única não está sendo cobrada por esta candidata.

## Teste

O workflow usa PostgreSQL descartável, funções oficiais capturadas somente para comparação de comportamento, e claims sintéticas. Não acessa Supabase, Cloudflare, pagamento ou produção. As funções oficiais no fixture não devem ser reinstaladas. O SQL de revisão não contém COMMIT nem dados fictícios. O ensaio verifica inexistência de cobranças prévias, recusa de ativação legada antecipada, isolamento do cliente, assinatura, expiração, revogação, idempotência e preservação de plano legado.

`PRODUCTION_DB=NO; DEPLOY=NO; ADMISSION=CLOSED; BILLING=NO`
