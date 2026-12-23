# Instruções para agentes — mso-create-server

Este repositório contém os scripts e a documentação de preparação dos hosts
Linux do MSO. O perfil especialista está em `.codex/agents/mso-linux-platform.toml`;
a skill operacional comum está em `.agents/skills/mso-linux-platform/SKILL.md`.

## Regras do projeto

- Para host, rede, SSH, firewall, Docker ou bancos, use a skill de plataforma; leia README e scripts pertinentes ao alvo, não todo o repositório.
- Os scripts atuais exigem Ubuntu 26.04 (`resolute`). Confirme `/etc/os-release`
  no host e a versão dos pacotes antes de sugerir atualizações da matriz.
- Desenvolvimento Linux/WSL usa Docker rootless. Não use `sudo docker` nem o
  daemon rootful na stack de desenvolvimento. VPSs de HML/PRD usam os scripts
  com Docker Engine de sistema; são hosts separados e não compartilham dados,
  segredos, volumes ou alertas.
- HML mantém PostgreSQL 18 e Redis no host, hoje limitados a loopback nas portas
  15432/16379. Containers não alcançam esses listeners por loopback. Não abra
  as portas publicamente; só proponha acesso após determinar interface, origem,
  autenticação e regras de firewall.
- Confirme Composes aplicáveis e provas atuais no checkout do produto. Não declare HML/PRD prontos sem evidência nem copie o laboratório `infra/environments/dev/` para VPSs novas.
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

## Evidência de aceite

- Para cada critério de bootstrap, registre perfil, revisão, ambiente,
  comando, saída ou código de retorno e resultado observado. Use os estados
  `comprovado`, `reprovado`, `não verificado` e `não se aplica` (com justificativa).
- Sintaxe, fixtures, `--check` e execução em host são provas diferentes. Não
  declare host pronto sem os critérios operacionais aplicáveis comprovados.
- Para falha corrigida, comece pelo menor teste reproduzível com os mesmos dados antes/depois e depois rode o gate aplicável. Registre checkpoint de tarefa longa e logs filtrados, sem segredos. Se faltar prova ou aprovação exigida, deixe
  pendente. Veja o [roteiro de validação](README.md#evidência-de-bootstrap).

## Roteamento de agentes Codex — custo e risco

Classifique a solicitação e o risco antes de agir. **Padrão econômico: GPT-6 Luna Medium, velocidade Standard, execução direta.** Use Luna Medium para levantamento, documentação, CRUD, correções e testes delimitados; Luna High apenas quando a complexidade justificar (seletor/override explícito). Se Luna não resolver após tentativa focada ou a análise exigir arquitetura/debug multissistema, use GPT-6.2 Sol Medium (High somente se necessário); no workspace MSO há o perfil independente mso_sol_reviewer. Não abra um agente apenas para trocar o esforço; não repita contexto ou testes sem motivo. Revisão sem pedido de correção é leitura e achados concretos, sem editar.

Para mudança com risco real de violação de segurança, autorização/tenant, integridade de dados/migrations/seeders, bootstrap/infra sensível ou financeiro, preserve revisão final **independente do executor** com Astra High uma única vez, delimitada ao diff crítico, critérios e evidências já reunidas. Antes dela, rode sensores e corrija falhas comuns com Luna; use Sol para revisão intermediária somente se preciso. Reavalie com Astra apenas o trecho crítico que mudou. Não aceite risco crítico sem revisão; se o perfil estiver indisponível ou a cota não permitir, registre o bloqueio em vez de simular ou baixar a régua. Não execute ações destrutivas, commit/push/deploy sem autorização aplicável. Não use Fast/Ultrafast, Max/Ultra/Persistent nem agentes paralelos por padrão; um subagente por vez. Não altere o modelo do principal por alegação: o seletor da sessão controla o principal, os TOML controlam subagentes. Registre evidências e limitações, sem confundir modelo com prova.

Planejamento/implementação/diagnóstico Linux: mso_linux_platform. Revisão comum: Luna Medium; Sol se difícil. Alteração de segurança, acesso, firewall, bancos, bootstrap, dados ou deploy: mso_platform_critical_reviewer.
