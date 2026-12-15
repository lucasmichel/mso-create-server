# Instruções para agentes — mso-create-server

Este repositório contém os scripts e a documentação de preparação dos hosts
Linux do MSO. O perfil especialista está em `.codex/agents/mso-linux-platform.toml`;
a skill operacional comum está em `.agents/skills/mso-linux-platform/SKILL.md`.

## Regras do projeto

- Leia `README.md`, os scripts relevantes e a skill de plataforma antes de
  mudar procedimentos de host, rede, SSH, firewall, Docker ou bancos.
- Os scripts atuais exigem Ubuntu 26.04 (`resolute`). Confirme `/etc/os-release`
  no host e a versão dos pacotes antes de sugerir atualizações da matriz.
- Desenvolvimento Linux/WSL e a prévia privada HML usam Docker rootless. Não use
  o daemon rootful para essas stacks. O perfil legado HML e o bootstrap inicial
  de PRD usam Docker Engine de sistema; nunca compartilham dados ou segredos.
- A prévia HML mantém PostgreSQL 18 e Redis com ACL em sockets Unix privados da
  conta mso-cerebro-hml. O antigo loopback TCP 15432/16379 só existe no
  perfil legado explícito. Não abra essas portas publicamente.
- O checkout principal contém Compose para a prévia HML, sem implicar
  promoção para dados reais ou PRD. Não copie a antiga área
  `infra/environments/dev/` para VPSs novas.
- `mso-observability` e `mso-server-monitoring` têm fluxos e dependências
  próprios. Não os instale ou conecte implicitamente; confirme contratos,
  domínio, segredos e exposição antes de propor integração.
- Nunca exponha nem versione `.env`, chaves privadas, tokens, senhas ou dados de
  acesso. Não copie valores de arquivos privados de documentação para scripts,
  exemplos, logs ou respostas.
- Mantenha scripts idempotentes e com falha segura. Antes de alterar serviços,
  configurações ou dados existentes, identifique a propriedade, faça backup
  recuperável e preserve serviços desconhecidos. Não apague clusters, volumes
  ou regras para fazer o provisionamento prosseguir.
- Para SSH, exija conta administrativa individual sem login SSH de root e
  autenticação por chave. Nunca desative a rota de acesso atual antes de testar
  a nova chave em uma segunda sessão e validar `sshd -t`; preserve o console do
  provedor e a regra do firewall para a porta ativa.
- Para firewall, revise regras do host, do provedor, IPv4/IPv6, publicação e
  encaminhamento de portas do Docker. UFW isolado não comprova contenção de
  portas publicadas por containers.
- Ao alterar política operacional, atualize `README.md` no mesmo ciclo. Informe
  arquivos, comandos afetados, verificações executadas e pendências. Não rode
  provisionamento contra VPSs nem comandos destrutivos sem pedido explícito.

## OpenCode

- Abra o OpenCode na raiz do Git. Use apenas o arquivo de configuração
  opencode.json dessa raiz e as definições compartilháveis em .opencode/.
- O perfil OpenCode Linux está em .opencode/agents/mso-linux-platform.md.
  Ele referencia a mesma skill local que o perfil Codex. O catálogo geral
  permanece em meusAgentes; não copie configurações pessoais, tokens ou caches.
