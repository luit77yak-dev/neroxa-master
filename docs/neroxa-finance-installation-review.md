# Pacote financeiro V1 — revisão de instalação e reversão (#109)

**Status: NÃO INSTALÁVEL.** Este documento é um roteiro de revisão, não uma
autorização, migration, script de produção ou instrução para desabilitar gates.

## Evidências e escopo

- Leitura de catálogo em 10/12/2026: RLS habilitada para contratos, assinaturas,
  faturas, sessões de checkout e eventos de pagamento. As políticas financeiras
  de escrita são destinadas a SUPER_ADMIN, ADMIN e FINANCE, com associação ativa
  e aal2 verificados pelo helper instalado (algumas operações são mais restritas).
- Os grants de tabela de authenticated são mais amplos que as operações
  pretendidas para o novo fluxo. Sessões e eventos também possuem grants de
  tabela para anon, mas as políticas observadas não autorizam anon. Grants
  isolados não demonstram exposição efetiva de linhas.
- Não alterar grants, RLS, helpers existentes ou fluxo legado nesta revisão.
- O CI usa PostgreSQL descartável; handlers HTTP, respostas do provedor e
  identidade de teste não são evidência de autorização real instalada.

## Fronteiras obrigatórias do candidato

1. Operador Master: identidade Supabase verificada, associação ativa, aal2 e
   perfil financeiro permitido; resolver a fatura no servidor sob RLS.
   Revalidar sessão, ator, perfil e vínculo na mesma transação da reserva.
2. Worker de Checkout: somente criação autorizada de preferência TEST, consulta
   e persistência do resultado daquela reserva. Não pode conciliar pagamentos.
3. Worker de webhook: somente conciliação de pagamento consultado e validado
   no provedor; não cria preferências e não recebe identidade de operador.
4. Navegador/cliente: nenhuma permissão direta nas novas tabelas, recibos ou
   funções internas de conciliação. Não transportar service_role ao cliente.
5. Não transformar invoker em definer para resolver falta de privilégios.
   O teste permission-boundary.review.sql prova a ACL negativa e separação
   de entrypoints; não comprova execução autorizada dos corpos por workers.
   Os grants positivos mínimos, identidade transacional, sessão revogada,
   exposição da Data API e credencial dos workers ainda precisam de projeto
   e validação. Não reutilizar o GUC sintético como autorização real.

## Pré-requisitos de instalação

- Recuperar e fixar fontes e versões efetivamente servidas de Master, Checkout
  e webhook, incluindo rotas, gate, dependências e contratos de runtime.
- Levantar definições, ACLs, dependências e triggers afetados; capturar preimage
  e hashes em manifesto revisado. Não incluir segredos ou dados de clientes.
- Separar migration de preparação aditiva, ativação e reversão; gerar com CLI
  apropriada em ambiente local representativo. Sem migration automática via CI.
- Validar transações com perfis reais em ambiente isolado, incluindo sessão
  inválida/revogada, aal1, membro inativo, acesso anônimo e cross-tenant.
- Validar ciclo de entrega e renovação, recebimento duplicado e estorno,
  interrupções, limites, conciliação, auditoria e aprovação independente.
- Comparar manifesto com instalação atual imediatamente antes da execução;
  divergência de hash, preimage, permissões ou gates interrompe o processo.
- Exigir autorização específica e janela de manutenção para instalar/ativar.

## Reversão e preservação financeira

- Antes da ativação, validar restauração de definições e ACLs exatas em cópia
  descartável. Desativar somente a nova entrada comercial pelo gate existente;
  preservar webhook e capacidade de reconciliar pagamentos em trânsito.
- Não remover faturas, recibos, sessões, evidências ou pagamentos já registrados.
  Não reemitir cobrança automaticamente e não reverter pagamentos por SQL.
- Se houver pagamentos em trânsito ou mudança de schema incompatível, bloquear
  novas emissões, preservar evidências e reconciliar antes de qualquer reversão
  estrutural. Reversão destrutiva não é caminho padrão.
- A reversão só pode ser autorizada com preimage validada, plano de compatibilidade,
  evidência independente e verificação pós-operação. Não afirmar reversibilidade
  de uma migration que ainda não foi preparada e ensaiada.

**GO de instalação = NÃO.** Ainda não há pacote executável, runtime montado,
permissões transacionais reais ou homologação comercial final.
