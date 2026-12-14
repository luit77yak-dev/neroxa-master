# NEROXA — política de liberação V2 (governança proporcional)

Data: 14/12/2026. Decisão de direção: operação técnica individual, conforme declaração do fundador no PR #111, comentário 7702997400, e solicitação expressa de correção dos critérios após a auditoria Codex. Substitui a diretriz geral V1 para futuras decisões de release. Este registro não é aprovação de instalação, revisão humana independente, alteração dos pacotes congelados ou autorização de produção.

## 1. Responsabilidade e classificação

- A: visual, textos e usabilidade, sem mudança de acesso/dados — validação focal e decisão do fundador.
- B: operação isolada, reversível, sem mudança de fronteira — testes pertinentes, revisão técnica e decisão do fundador.
- C: dados persistentes e migrações — revisão do delta, pré-imagens, backup recuperável, dependências, janela, retorno e decisão específica.
- D: fronteiras de confiança, isolamento, autenticação, permissões, contratos, assinaturas e finanças — revisão técnica reforçada, análise dos efeitos, evidência positiva e negativa, decisão específica por escopo e risco residual. Revisão humana independente é obrigatória quando exigida por obrigação externa, proteção vigente ou artefato aplicável; não é requisito universal para toda mudança D. Em novas candidatas de escopo fechado e reversível, quando não houver exigência vinculante de independência humana, uma segunda análise técnica documentada, inclusive Codex, pode compor a avaliação do fundador. Exposição de dados entre clientes, privilégio indevido, cobrança ou assinatura não autorizada, perda de histórico e falhas materiais não podem ser aceitas por mera decisão administrativa. Alterações de alto impacto sem evidência suficiente permanecem HOLD.

As contas luit77yak-dev e dev-luizt5 pertencem ao mesmo fundador. A aprovação da segunda conta é administrativa; automação é segunda análise técnica, não segundo profissional humano. Nunca alterar evidência, assinar por terceiro, dispensar controle técnico, enfraquecer proteção GitHub/Environment ou tratar ausência de evidência como PASS.

## 2. Critério R5 corrigido para novas decisões

Separar paridade de catálogo, instalação/reversão, cobertura sintética e cobertura funcional de registros reais. Se não existirem casos reais elegíveis, não exigir a criação de vendas fictícias em produção nem a repetição de backup/restauração apenas para procurar os mesmos casos. Registrar 0 elegíveis e N/A quanto à disponibilidade de amostra, conservando o resultado histórico BLOCKED_LEGACY_COVERAGE. N/A não é PASS.

Uma candidata futura fechada pode usar o conjunto de evidências alternativas: clone representativo com paridade de catálogo/ACL, instalação e reversão da unidade exata aprovadas, casos sintéticos dos planos afetados e análise de todos os caminhos legados efetivamente modificados. Registrar o que os testes não mediram. Se o impacto de uma escrita legada alterada permanecer sem evidência pertinente, usar ensaio focal e descartável desse caminho ou manter a etapa HOLD; não repetir suites aprovadas sem mudança de bytes, ambiente ou risco. Decisão de risco residual deve especificar dados/funcionalidades atingidos, controles compensatórios, limites e condições de parada. Sem evidência de isolamento, integridade ou recuperação não há liberação.

## 3. Aplicação à Promissão — registro de avaliação, não autorização

- Base d0032e7f13fc3b458a4e54d295d47f1d307d376c; PROD R2 custódia cd1bcc9c57aeaa4c28b2fdf51c270bb59daf6975; Master f42e516c21ff9f868baa1d7dd8798e31eaf3a777.
- R5 real 49205385901: paridade, instalação e reversão no laboratório PASS; 0 casos legados elegíveis antes/durante/depois; resultado original BLOCKED_LEGACY_COVERAGE; outras escritas NOT_MEASURED_ON_THIS_RESTORE. Sintético 49203712291: leitura/resposta 3/3 no escopo ensaiado. Pela V2, indisponibilidade de amostra real não é motivo isolado para repetir R5; risco residual permanece e o critério alternativo exige verificar a cobertura dos caminhos modificados.
- R2 49297400843: 10/10 fixture; não equivale a validação produtiva. Runtime local 49217808617: 205 PASS, 3 skipped, 13/13 controles, checkout 0855bd9 (pai de 20440a7), não f42e516. Codex: 64 testes focais, lint e build relatados; runtime hospedado exato NOT RUN.
- PR #112: delta de 9 arquivos, aprovação administrativa dev-luizt5 registrada em 14/12 às 12h25 BRT; permanece draft, sem merge. Não confundir aceitação do código com aprovação de instalação.
- Pacote integrado f42e516: SHA-256 bd757a60143d84c16ffaca4535b702ddea13faa2dec068e8b63435d3b57a62fb; conferidos 10/10 itens de SHA256SUMS nesta revisão.
- Base install 262d731a7db952864590634a6e7ead973e450af140f51f68abcd4951c6b96c48; reverse 31c65f2d0719ce7acc1a80575f18cb18986b26f43ed5558d9b0d34bab252a0b4.
- R2 install 4859325b13c59703a3ec028101fbf1ccbc907eb0e1c81e76941e592cccd6ffc1; reverse 1513a65f4500a651f57d67699886880bf06cef8da33593f8be473d4a06ca9376.

G1: diretriz geral corrigida. Pacotes atuais continuam sujeitos à exigência específica de revisão humana independente do seu registro de release; não reclassificar retroativamente esses pacotes como autorizados. Para uma nova decisão sob V2, identificar formalmente as condições aplicáveis, preparar candidata/registro sucessor que respeite controles existentes, revisar impacto e evidências no escopo escolhido e obter autorização específica. Se uma condição vinculante exigir independência humana, satisfazê-la ou manter HOLD. Não substituir o revisor por duas contas ou Codex. Não editar manifesto congelado nem desligar gates.

G2: aproveitar backup cifrado de 13/12 recuperado em laboratório e preflight 7703228181. Na janela, verificar adequação do backup, pré-imagens completas, ACL/roles/dependências/triggers/RLS, quiescência, locks, TLS verify-full e identidade direta do projeto. STOP em divergência ou commit ambíguo. Não repetir operação sem readback.

G3/G4: instalação fechada somente após requisitos aplicáveis e autorização específica. G5/G6: runtime e bindings dedicados, sem abrir Data API ou credencial privilegiada; validação hospedada exata e recuperação real. G7: proposta autorizada para o titular correto. G8/G9: contrato definitivo, instrumento, assinatura, admissão e aceite operacional exigem composição e autorizações próprias. R2 é Proposal Only; não habilitar contrato/assinatura/cobrança por instalação fechada. Implantação R$149,90 na entrega documentada; mensalidade R$99,90 somente após aceite operacional expresso.

## 4. Registro mínimo da decisão de release

Versão/hashes; classe e escopo; ambiente e janela; responsável; evidências e limites; decisão sobre risco; verificações prévias; reversão e STOP; decisão expressa de GO/HOLD. Nenhum PASS inferido, nenhuma assinatura fictícia. A documentação de governança não substitui o resultado de um gate técnico ou autorização específica de implantação.

Estado nesta revisão: política V2 registrada em branch de documentação, R5 histórico preservado, avaliação de cobertura alternativa a completar, produção HOLD, comercial NO_GO. Nenhum código funcional, SQL, permissão, credencial, workflow, PR aprovada ou ambiente produtivo alterado.
