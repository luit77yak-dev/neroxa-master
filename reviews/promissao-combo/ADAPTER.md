# Integração candidata PDV / cozinha (HOLD)

Adapter revisado do diff local do artefato 16592435451. Verifica explicitamente o escopo do operador e bloqueia tanto produto quanto categoria durante a validação. O teste usa uma base sintética com duas instâncias, papéis NOLOGIN, RLS, locks e uma tabela de linhas de exercício. Demonstra somente a integração do adaptador, a recusa de escritas indevidas e o snapshot histórico. Não exercita o create_pdv_order, checkout_quote, read_own, RLS nem constraints nativos completos. A função de escopo no fixture é fixa, não autenticação real. Os grants são exclusivamente do ensaio, não proposta de grants produtivos.

O pacote congelado não foi modificado. Próximo passo: integrar o diff no ensaio integral de custódia e validar todas as superfícies legadas, edição de catálogo e idempotência. Não instalar separadamente.
