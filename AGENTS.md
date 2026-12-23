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

Antes de agir, classifique a solicitação: implementação, correção, revisão ou tarefa simples/documentação; classifique risco (normal/crítico). Planeje com Luna High. Para tarefa direta de baixo risco, prefira Luna Medium ao abrir a sessão; se já estiver em High, execute diretamente, sem delegar só para trocar esforço. Em dúvida sobre o risco, adote a classificação mais conservadora. Implementação/bug: Luna High no escopo pertinente; prove regressão e execute o gate. Revisão sem pedido de correção: somente leitura e achados concretos, não edite.

Para mudanças críticas (segurança, autorização, tenant, dados/migrations/seeders, inicialização/infra de risco ou financeiro), delegue explicitamente ao perfil Astra High **independente do executor**; aguarde o resultado antes do aceite. Trate falha/lacuna com correção focada e nova revisão pertinente. Não execute operações destrutivas ou publique sem as autorizações aplicáveis. Se um perfil/modelo estiver indisponível, registre bloqueio do aceite crítico, sem simulá-lo. O orquestrador não troca seu próprio modelo automaticamente; o seletor da sessão controla o principal, os perfis TOML controlam os subagentes. Use Max apenas se necessário e autorizado pelo usuário; não lance agentes paralelos por ritual. Retorne resumos com critérios, comandos/exit codes e lacunas; não confunda escolha de modelo com prova de qualidade.

Planejamento/implementação/diagnóstico Linux: mso_linux_platform. Revisão comum: Luna High. Alteração de segurança, acesso, firewall, bancos, bootstrap, dados ou deploy: mso_platform_critical_reviewer.
