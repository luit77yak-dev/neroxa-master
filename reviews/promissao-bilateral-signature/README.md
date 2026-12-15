# Assinatura bilateral Promissão — revisão da fronteira privada

15/12/2026. Produção HOLD. CI do PR #120 aprovado; não confundir com instalação.

## Evidência real, somente leitura

O inventário do catálogo PostgreSQL de neroxa-solutions-hub confirmou que as rotinas de emissão, revisão, assinatura do cliente e assinatura da NEROXA estão instaladas, com EXECUTE reservado a postgres. O dispatcher amplo também está fechado. O RPC nativo de registro do instrumento já existe e não está concedido a authenticated. Não reinstalá-lo. A criação privada de rascunho do PR #119 ainda não existe no banco. Os fences de contratos, assinaturas, instâncias e mensalidades permanecem ativos. O arquivo preflight.readonly.sql preserva fingerprints e permite verificar alterações de preimagem sem chamar as rotinas. Não inclui dados das partes ou documento real.

## Candidata de transporte

contract-private-signature.ts é um adaptador isolado, não ligado a handler ou binding de produção. Cinco operações fixas; três gates independentes ISSUE, CUSTOMER e PROVIDER. Exige proposta/cliente/contrato fixos, hash e versão, MFA, identidade e sessão, origem separada, expiração e autorização com janela de até 24h. Verifica os recibos, não altera a decisão comercial, não aceita operações de treinamento/ativação/cobrança. Confirma a integridade do texto, preservando o JSON integral do pacote. Testes usam query simulada; não constituem prova PostgreSQL.

O contrato de interface proposto para as cinco funções privadas é (claims jsonb, cid uuid, org uuid, payload jsonb) -> recibo jsonb. Os nomes de funções no adaptador são propostas, não funções instaladas. Emissão/revisão retornam document, signingAvailable, signature_status, contract_status DRAFT, billing_started false. Assinatura retorna ok true, contract_id, version, sha256, party, signature_status, contract_status DRAFT, billing_started false, todos conferidos após a mutação. Nenhum fallback ao dispatcher amplo. Não conectar antes de implementar e homologar o SQL.

## Próxima etapa impeditiva: composição PostgreSQL descartável

1. Recuperar as definições exatas e ACL do catálogo; validar preimages. Compor a correção do recibo, criação de rascunho e registro nativo já instalado. Não fazer grant genérico.
2. Criar autorização independente para emissão do rascunho, vinculada ao snapshot, instrumento registrado, perfil legal aprovado, proposta aceita, operador e sessão. Emissão não pode criar assinatura; confirmar o pacote congelado.
3. Só depois da emissão, provisionar autorização separada de assinatura para o documento exato, duas identidades reais e sessões específicas. Reutilizar signature_authorized, customer_sign e provider_sign. Vincular ao canal e papel em SQL, não apenas à aplicação.
4. Revisar proposal_stage_later_fence a partir da preimagem composta do PR #119. Permitir apenas UPDATE das colunas da emissão e das duas assinaturas autorizadas, com estados DRAFT/NOT_SENT -> DRAFT/PENDING_CUSTOMER -> DRAFT/PENDING_NEROXA -> DRAFT/SIGNED. Validar todos os demais campos imutáveis e manter os fences de assinatura, escopo, instância, assinatura comercial e cobrança. Não reativar o plano. Negar acesso direto pelas funções legadas. Nenhum grant no patch de revisão.
5. Ensaiar com PostgreSQL descartável, roles reais de transporte simuladas, credenciais sintéticas, ACL/owner, preimages, rollback, concorrência, repetição após perda de resposta, troca de documento, preço/escopo/cliente, sessão expirada/revogada, inversão de papéis, tentativa de assinatura sem instrumento e confirmação falsa. Verificar zero novos registros de assinatura fora da autorização e zero assinaturas comerciais, cobranças, instâncias ou alterações no plano. Rever o acesso direto ao RPC de registro.
6. Apenas após o ensaio aprovado, integrar o adaptador aos handlers privados e ao portal autenticado. Preservar o allowlist atual de propostas até revisão específica da nova rota. Validar navegador e rollback. Exigir autorização produtiva por etapa e instrumento integral revisado.

Não executar mudanças em produção. Implantação R$ 149,90 na entrega, mensalidade R$ 99,90 após aceite operacional expresso. Assinatura não implica entrega ou aceite operacional. A minuta R02 não constitui aprovação do texto integral.
