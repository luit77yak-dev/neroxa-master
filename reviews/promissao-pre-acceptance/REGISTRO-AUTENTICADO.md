# Registro autenticado do instrumento — candidata HOLD

O complemento `instrument-registration.review.sql` implementa registro vinculado à identidade nativa autenticada, MFA AAL2, sessão e operador ativos, autorização privada específica por contrato e hash, snapshots do contrato/proposta, validade e revogação. Reutiliza a função de registro imutável existente. Não aceita claims fornecidas pelo cliente e não emite contrato, assina, provisiona ou cobra. A tabela de autorização não tem escrita de cliente. O RPC nasce sem EXECUTE para PUBLIC, anon, authenticated e service_role. Não há autorização real incluída.

O revisor independente deve conferir os snapshots em UTC, o texto final, identidade, valores e escopo. A inclusão de uma autorização e eventual liberação do RPC exigem revisão específica; o hash não comprova aprovação jurídica. O grant temporário do ensaio existe somente dentro do savepoint sintético e é revertido. A CI existente verifica ausência de autorização, AAL1, cliente, versão, hash, registro, replay, revogação e ausência de efeitos de assinatura/faturamento.

Este complemento não integra o pacote fechado previamente homologado. A composição, reversão, ACL/owner, transporte de interface e autorização real ainda exigem revisão. Não executar em produção nem alterar a proteção existente.
