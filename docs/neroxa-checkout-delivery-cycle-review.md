# Checkout e início do ciclo — integração comercial (#109)

Estado: desenho candidato; não altera as rotinas instaladas.

## Evidência no código

- `src/routes/master-checkout.tsx` apresenta a soma de price_monthly e
  setup_price do catálogo. A chamada a mercado-pago-checkout envia planId,
  dados do comprador e returnOrigin, sem identificador de fatura/contrato.
  A tela está rotulada como teste. Não é evidência de cobrança comercial
  vinculada à proposta aceita.
- `src/features/master/subscriptions/services.ts` ativa a assinatura TRIAL
  após confirmação de pagamento. A renovação utiliza o preço recorrente e
  current_period_end. A rotina SQL de ativação candidata ainda define datas
  na criação da assinatura.
- `src/features/master/implementation/services.ts` liga a instância à
  assinatura e chama os RPCs existentes de implantação. A migration
  20261007090000 exige assinatura ACTIVE para preparar a implantação.
  A migration 20261004120500 permite que o último job COMPLETED ative uma
  instância PROVISIONING, mas preserva suspensão e arquivamento.

As migrations são referências do repositório, não confirmação da versão
instalada. Não foi localizada a implementação do handler de checkout ou
webhook nos caminhos investigados. É necessário recuperar e validar os
handlers efetivamente publicados antes de integrar.

## Separar pagamento, entrega e renovação

1. Criar primeira fatura por contrato assinado e proposta aceita; usar o total
   congelado, inclusive implantação. Manter a recorrência separada.
2. Checkout comercial recebe uma referência de fatura autorizada no servidor.
   O servidor recupera organização, assinatura, contrato, moeda e total
   imutável; nunca aceita valor ou identidade arbitrária do navegador.
   Vincular sessão/intenção de pagamento à fatura, com idempotência e
   verificação de propriedade; preservar gates de acesso existentes.
3. Webhook verifica origem conforme o provedor, obtém pagamento confiável,
   compara referência, moeda e total, valida estado e reconcilia uma vez.
   Redirecionamento de sucesso não confirma pagamento.
4. Preservar ACTIVE como estado financeiro que permite iniciar a implantação.
   Não usar apenas ACTIVE como evidência de serviço disponibilizado.
   Registrar separadamente evento de entrega operacional, verificando
   assinatura paga, instância vinculada, conclusão válida e acesso operacional.
   Não reiniciar o ciclo em retry, suspensão, reativação ou nova manutenção.
5. Ancorar o primeiro ciclo à data de entrega confirmada no fuso de Brasília.
   Usar a regra de mês civil com ajuste ao último dia do mês; a função pura
   initialMonthlyServicePeriod cobre o cálculo, não a autorização do evento.
   Bloquear renovação automática antes da entrega, mesmo se a assinatura
   estiver financeiramente ACTIVE. Não alterar o vencimento da fatura inicial.
6. Não reancorar contratos históricos nem modificar registros pagos. Avaliar
   impacto da unicidade subscription_id/reference_month e dos consumidores
   de datas antes de criar a migration efetiva.

## Casos de integração pendentes

- Proposta com desconto ou catálogo alterado depois do aceite.
- Fatura de outra organização, contrato não assinado e referência inexistente.
- Valor/moeda divergentes, sessão expirada, webhook repetido, pagamento parcial
  e estorno; nenhuma ativação por retorno do navegador.
- Pagamento hoje e entrega dias depois; vencimento inicial preservado,
  renovação somente após ciclo completo desde entrega.
- Entrega em 31 de janeiro (ano comum e bissexto); tentativas de reentrega,
  falha no provisionamento, suspensão e concorrência.
- Teste de RLS/ACL, identidade do ator, rastreabilidade e isolamento no
  ambiente representativo. Nenhum novo pagamento real é necessário para
  esta fase.
