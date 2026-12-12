# Pacote comercial consolidado — HOLD

Esta candidata une os módulos comerciais aprovados no PR #111 em um único SQL fechado, com manifesto e hashes das pré-imagens de 14 funções oficiais. O arquivo contém apenas código revisado e o cadastro inativo do plano personalizado; não contém fixtures, dados de clientes, assinaturas, cobranças ou COMMIT. A montagem extrai somente a extensão de escopo revisada do arquivo de fixture; as funções oficiais capturadas servem para comparação, não para reinstalação. A conversão revisada altera a função nativa específica, preservando o restante. O dispatcher comercial fica sem EXECUTE inclusive para service_role, como contenção adicional.

O ensaio verifica compatibilidade com a estrutura sintética, preservação do catálogo legado, bloqueio do checkout e rollback integral da instalação fechada. Não é instalação real, prova de equivalência de todo o schema/RLS, nem autorização de produção. Uma próxima revisão deve comparar os hashes reais, dependências, proprietário/ACLs, permissões efetivas, backup e contenção após commit. Não executar este SQL em produção.

Ainda falta a admissão operacional pré-aceite: o Food exige assinatura ACTIVE e a alocação ainda bloqueia membros, domínio e jobs. Não criar assinatura fictícia nem abrir exceção global. Preservar o Demo V32 no domínio existente. A instalação fechada e a admissão devem ser autorizadas especificamente; formalização, identidade, configuração e testes reais permanecem pendentes. WhatsApp é evolução independente.

## Consolidação da candidata de registro autenticado

A montagem inclui o complemento de registro autenticado já ensaiado separadamente, com tabela de autorização vazia, RLS e RPC sem execução por PUBLIC, anon, authenticated ou service_role. A reversão inclui o novo RPC e exige ausência de histórico e correspondência do corpo da função. A CI do pacote deve validar instalação fechada, rollback e reversão após commit sintético. O manifesto anterior e seu ensaio local não autorizam este novo artefato. Não liberar transporte, assinatura, admissão ou faturamento.
