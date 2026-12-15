# Promissão — ensaio de navegador da assinatura

HOLD. Reutiliza o SQL focal aprovado no run 49637270329 e os componentes reais do PR #123, CI aprovado no run 49639805559. Nenhuma modificação dos arquivos de aplicação ou SQL aprovados.

O harness substitui a sessão Supabase, MFA e a fronteira HTTP do serverFn por uma sessão exclusivamente sintética e usa o adaptador TypeScript real, com operações PostgreSQL parametrizadas no aplicativo e mapeadas para cinco funções fixas no laboratório. O PostgreSQL é descartável, sem rede. Chromium intercepta todas as requisições; nenhuma solicitação deve alcançar os hosts reais. Exercita emissão com MFA, assinatura no celular, confirmação explícita, perda da resposta depois da gravação, recarga, assinatura da prestadora e leitura final, com ausência de cobrança e instância. Não há envio real ou uso de credenciais reais.

Limites: o harness não é o Worker compilado; não comprova autenticação real, MFA real, configuração de serverFn, Hyperdrive, SSR, WAF, CSS final nem restauração integral. O ensaio verifica os componentes, adaptador e banco focal. A validação Workers compilado e as autorizações de produção permanecem bloqueadas. O instrumento é sintético e não é o documento do Anderson.
