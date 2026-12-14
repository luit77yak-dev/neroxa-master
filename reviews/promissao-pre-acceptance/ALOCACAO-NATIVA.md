# Alocação nativa fechada — candidata HOLD

A revisão anterior reservava apenas metadados comerciais. Esta candidata ensaia a criação de uma instância Food nativa em PROVISIONING, com subscription_id nulo, vinculada de modo único à preparação bilateral. A alocação usa um procedimento privado proposto e o caminho oficial de inserção, com verificação adicional por trigger independente. Nenhuma função existente de ativação, conclusão de job ou identidade foi substituída.

O vínculo é permanente nesta revisão. Não há job operacional, domínio registrado, membro admitido, pedido real, pagamento ou cobrança. O domínio compartilhado permanece intocado. A reserva revogada ou expirada não pode ser alocada novamente. Não instalar esta candidata isoladamente: a conversão suportada após aceite e a homologação real precisam ser revisadas conjuntamente.

A estrutura das tabelas e os guards nativos foram consultados somente para leitura no projeto; o fixture replica o subconjunto relevante e usa prontidão estrutural falsa. O ensaio não constitui prova de equivalência completa ao banco real, não inclui runtime Worker nem testes físicos.

Próxima integração necessária: definir execução de homologação de escopo limitado e transição única de vínculo à assinatura efetivamente ativada após aceite, sem liberar TRIAL globalmente. O guard nativo atual continua recusando alteração de subscription_id. Não abrir operação, nem executar SQL HOLD para contornar o impedimento.
