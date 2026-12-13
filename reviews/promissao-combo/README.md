# Cotação de combos — HOLD

Implementação candidata em PostgreSQL para os cinco combos do cardápio recebido, com preços em centavos, quantidade de sabores, revisão explícita, vínculo de instância e fotografia canônica da composição. A regra de repetição deve ser confirmada antes de habilitar qualquer oferta. Dados dos testes são sintéticos, não cadastro do cliente.

O schema de revisão não é o schema produtivo. O próximo passo de integração é vincular o catálogo autoritativo e o escopo verificado do PDV isolado, reutilizar a função na cotação e no registro atômico do pedido (incluindo idempotência e histórico de composição), implementar edição pelo OWNER com revisão monotônica e travas do catálogo, e conferir a tela de cozinha. Não aceitar preço, identidade da instância ou configuração vindos do navegador como autoridade. Não habilitar o endpoint nem criar pedidos até que esses caminhos sejam validados.

Meio a meio permanece no contrato PDV_HALF_V1 original: preço fixo R$72,99 e pares somente após confirmação; limite de 200 pares ainda requer solução se o proprietário confirmar todos os sabores. Não expandir pares automaticamente. Não incluir bordas/adicionais de combos sem regra confirmada.

Sem alteração dos artefatos 16591398901, 16592435451 e 16641184371. Nenhum grant de runtime ou instalação. Testes PostgreSQL no workflow de revisão existente, com transação revertida.
