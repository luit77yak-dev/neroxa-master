# Conferência privada do instrumento — HOLD

Este utilitário offline prepara a conferência do texto integral antes do registro privado já previsto em `neroxa_preacceptance.register_instrument`. Não cria uma nova rota, não conecta ao banco, não registra assinatura, não gera SQL de instalação e não abre transporte ou faturamento. A minuta R02 não é instrumento aprovado.

## Procedimento

1. Confirmar partes, representação, condições fiscais, escopo, vencimentos, prazo, suporte, cancelamento e privacidade; obter revisão profissional e aprovação expressa do texto integral.
2. Preservar o texto integral aprovado como UTF-8, sem BOM, em arquivo privado fora do checkout. Revisar o texto efetivamente exibido e assinado, e não somente o DOCX. O hash deve corresponder aos bytes exatos do texto aprovado, sem normalização posterior.
3. Em arquivo JSON privado separado, registrar a referência da revisão independente, o UUID e a versão do contrato em rascunho e o SHA-256 aprovado. Campos: `contract_id`, `version`, `sha256`, `review_reference`. Não inventar aprovação, contrato ou identidade. Não guardar documentos, credenciais ou metadados reais no GitHub.
4. Com ambos os arquivos em diretório privado, permissões 0600, executar a partir do checkout:

   ```bash
   node reviews/promissao-pre-acceptance/private-instrument-preflight.mjs \
     "$HOME/private-contract/instrument.txt" "$HOME/private-contract/review.json"
   ```

5. `PRIVATE_INSTRUMENT_PREFLIGHT_PASS` confirma apenas integridade dos bytes e validações de formato. Não comprova autenticidade da referência, revisão jurídica, identidade ou correspondência com o contrato no banco. Os marcadores de minuta são uma verificação auxiliar, não um detector completo de pendências.
6. Após autorização específica de instalação e do caminho de registro, a operação privada deverá usar a identidade verificada do operador real, conferir a proposta aceita, a versão, o cliente, os valores e o escopo, e chamar a função existente com o texto integral. Conferir o hash retornado e a leitura do documento. Não injetar claims manualmente, não conceder acesso genérico ao schema, não contornar o gate de assinatura. Se a operação autorizada não existir, manter HOLD.

O pacote SQL homologado fica intacto. Não executar em produção nesta fase. Nenhuma assinatura, emissão, admissão ou cobrança decorre deste preflight.
