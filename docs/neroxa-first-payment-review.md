# Primeira cobrança mensal — revisão P0 (#109)

Estado: proposta de correção, não executável como migration e não instalada.

## Evidência instalada

A leitura do catálogo PostgreSQL confirmou que
`public.activate_neroxa_contract_and_subscription(uuid)` cria a assinatura com
`price = v_contract.recurring_value` e a primeira fatura com
`amount = v_contract.recurring_value`. Ambos são numeric(12,2). O contrato
possui setup_value numeric(12,2) NOT NULL DEFAULT 0. A renovação usa o preço
recorrente da assinatura.

## Alteração candidata

Dentro do ramo SUBSCRIPTION/MONTHLY, após validar as partes, proposta aceita,
assinatura bilateral e valores congelados, calcular em numeric:

```sql
-- Fragmento para revisão; não executar isoladamente.
v_first_amount := v_contract.setup_value + v_contract.recurring_value;
```

O valor deve ser finito, não negativo, em BRL, caber em numeric(12,2) e coincidir
com as condições da proposta aceita. A recorrência deve ser positiva.
Não aplicar a regra mensal a contratos anuais ou permanentes sem política
específica. Não consultar o catálogo atual para recompor valores aceitos.
Não alterar o valor da assinatura para o total inicial.

Preservar o bloqueio da linha do contrato, permissões, assinatura bilateral,
transições e demais gates. Verificar unicidade e idempotência sob concorrência,
inclusive entre contratos distintos do mesmo cliente/plano. Não criar cobrança
para registros legados já ativados; não alterar faturas históricas.

## Ciclo de serviço

O vencimento inicial é o da cobrança pré-implantação. A rotina atual ancora
current_period_start/end no dia da ativação contratual, enquanto o contrato
determina o início do serviço após disponibilização do acesso operacional.
Antes da implementação definitiva, identificar o evento autorizado de
provisionamento e os consumidores dessas datas no financeiro, Checkout, webhook
e renovação. A confirmação de pagamento isoladamente não comprova entrega.
Não sobrecarregar estados ou liberar acesso prematuramente.

## Casos mínimos em ambiente isolado

- Essencial: 229,80 inicial e 79,90 recorrente.
- Profissional: 399,80 inicial e 149,90 recorrente.
- Premium: 749,80 inicial e 249,90 recorrente.
- Implantação zero, descontos congelados, valores divergentes, negativos,
  NaN, overflow de numeric(12,2), moeda incorreta e ausência de proposta.
- Repetição, concorrência, acesso não autorizado, assinatura incompleta,
  contrato histórico, anual e permanente.
- Checkout e webhook conferem valor exato da fatura, sem duplicação; renovação
  não inclui implantação e não antecipa o período de serviço.
- Evidência offline, revisão independente e aprovação específica antes de
  qualquer alteração instalada. Não repetir pagamento real já homologado.
