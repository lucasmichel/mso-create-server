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

Classifique a solicitação e o risco antes de agir. **Padrão de modelos MSO (25/12/2026): Luna Medium para tarefas simples e testes repetitivos; Luna Max para implementação complexa, arquitetura/debug multissistema e orquestração de rodadas; Astra 6.3 Low para auditoria independente de maior risco.** Use apenas estas duas famílias de modelos, velocidade Standard e um subagente por vez. Não use Luna Max em tarefa trivial, nem Astra acima de Low sem autorização explícita. Revisão sem pedido de correção é leitura e achados concretos, sem editar. Não abra agente só para trocar esforço; não repita contexto ou testes sem motivo. O seletor da sessão controla o principal, TOML controla subagentes.

Para mudança com risco real de violação de segurança, autorização/tenant, integridade de dados/migrations/seeders, bootstrap/infra sensível ou financeiro, exija revisão final **independente do executor** com Astra Low, delimitada ao diff crítico, critérios e evidências. Antes dela, verifique e corrija falhas comuns com Luna; revisão difícil pode usar Luna Max. Reavalie apenas trechos alterados e regressões pertinentes. Não aceite risco crítico sem prova; se revisor indisponível, cota insuficiente ou parecer inconclusivo, registre bloqueio sem simular aceite nem reduzir a régua. Não execute ações destrutivas, commit/push/deploy sem autorização aplicável. Não use Fast/Ultrafast, Ultra/Persistent nem agentes paralelos por padrão.

**Todo prompt de trabalho MSO, inclusive para projetos novos, deve incorporar Generate → Evaluate → Refine:** contrato e matriz de critérios/pesos antes de começar; implementação e testes; avaliação crítica independente com nota 0–100; correção das reprovações, reteste e nova avaliação até atingir a meta (padrão ≥95/100, todos os critérios obrigatórios comprovados, zero falha crítica). Nota alta não compensa falha de segurança, integridade, fluxo essencial ou gate obrigatório. Avaliador não edita nem aprova trabalho próprio; item sem evidência recebe zero; não mude os pesos para aprovar. Registre nota inicial/final, cada rodada, correções, comandos, exit codes e evidências, inclusive auditoria final. Limite padrão de cinco rodadas de correção; se não atingir a meta, informe reprovado/bloqueado e as pendências, sem liberar. Para tarefa trivial use rubrica mínima e uma rodada se suficiente, sem delegação ritual; exigência independente permanece para tarefas substanciais/ambíguas ou de alto risco. O contrato canônico está em meuSistemaOnline/docs/_meta/PADRAO-ATIVIDADES.md, seção 4.2.

Planejamento/implementação/diagnóstico Linux: mso_linux_platform. Revisão comum: Luna Medium; Sol se difícil. Alteração de segurança, acesso, firewall, bancos, bootstrap, dados ou deploy: mso_platform_critical_reviewer.
