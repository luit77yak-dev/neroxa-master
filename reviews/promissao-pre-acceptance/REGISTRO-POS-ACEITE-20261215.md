# Registro do instrumento Promissão — candidata restrita

15/12/2026. HOLD produtivo. O aceite comercial de 15h53 não é assinatura.

- Implantação única R$ 149,90 na entrega; não na assinatura.
- Mensalidade R$ 99,90 após aceite operacional expresso, sem antecipação.
- Escopo V1 preservado; sem integração automática iFood nem atendimento por voz.
- O PR anterior integra a criação de rascunho DRAFT / NOT_SENT. O registro real ainda exige esse rascunho e a autorização privada específica.

A minuta R02 e a consolidação anterior permanecem como documentos históricos para conferência. Não registrar seus bytes como versão definitiva. Conferir partes, representação, enquadramento fiscal, prazo, vencimentos, forma de pagamento, suporte, cancelamento, anexo de privacidade e aprovação profissional do texto integral. Não guardar documento integral real, CPF, dados privados, hash de aprovação real ou credenciais no repositório.

A interface reaproveita InstrumentRegistration. O transporte usa o RPC nativo existente, com JWT verificado, MFA, origem Master, contrato fixo, operador e sessão autorizados, hash aprovado e janela de até 24 horas. Mantém NEROXA_PROPOSAL_ONLY_ENABLED=true e exige NEROXA_INSTRUMENT_REGISTRATION_ENABLED=true; os novos parâmetros são NEROXA_CONTRACT_DRAFT_ID, NEROXA_INSTRUMENT_OPERATOR_ID, NEROXA_INSTRUMENT_SESSION_ID, NEROXA_INSTRUMENT_SHA256, NEROXA_INSTRUMENT_STARTS_AT e NEROXA_INSTRUMENT_EXPIRES_AT. São apenas controles do servidor, não substituem as autorizações SQL.

O SQL de registro autenticado existente não foi alterado. Antes de conceder qualquer EXECUTE, conferir a composição real dos gates, autorização SQL por operador e documento, acesso nativo direto ao RPC (que não passa pela interface), revogação, sessão, preimages, snapshots UTC, custódia e reversão. Não habilitar a etapa se essa revisão não for aprovada. Nenhum grant, autorização real, emissão, assinatura, cobrança ou instalação está incluído.

Teste de interface/transporte não substitui ensaio integrado com banco descartável. Sem ativação até revisão independente.
