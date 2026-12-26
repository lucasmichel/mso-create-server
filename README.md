# Criar e preparar servidores MSO

O perfil especialista para manutenção dos hosts está em
`.codex/agents/mso-linux-platform.toml`; a skill associada fica em
`.agents/skills/mso-linux-platform/SKILL.md`. O perfil da área de trabalho
`../.opencode/agents/mso-linux-platform.md` usa o esquema do OpenCode 2.

Este guia parte de uma VPS nova com Ubuntu Server 26.04 LTS. Os scripts
conferem essa versão e encerram sem instalar pacotes se o sistema for outro.
Eles preparam o host; veja abaixo o que cada ambiente ainda exige depois.

## 1. Criar a VPS e preparar o acesso

No painel do provedor, crie a VPS com Ubuntu Server 26.04 LTS e anote o IP
público e a porta SSH informada pelo provedor. Mantenha a regra dessa porta
permitida no firewall do provedor. Os scripts MSO não alteram SSH nem firewall.

Conecte-se inicialmente pelo console do provedor ou pela conta administrativa
inicial da imagem (por exemplo, `ubuntu` ou `admin`). Crie uma conta individual
com `sudo`; não use `root` para as operações diárias. Neste exemplo, a conta é
`msoadmin`:

```bash
sudo adduser msoadmin
sudo usermod -aG sudo msoadmin
id msoadmin
sudo -l -U msoadmin
```

Se você já estiver no console como `root`, remova `sudo` dos comandos. `adduser`
pedirá uma senha para a conta; use uma senha exclusiva e guarde-a no cofre.

Atualize a imagem antes de instalar aplicações e confira se o sistema pede
reinicialização. Mantenha acesso pelo console do provedor durante a manutenção.

```bash
sudo apt update
sudo apt upgrade
sudo apt install ca-certificates curl
test ! -e /run/reboot-required || cat /run/reboot-required
```

### Criar uma chave SSH no computador

No Linux ou terminal Linux do WSL:

```bash
ssh-keygen -t ed25519 -a 64 -C "mso-admin"
```

Aceite o caminho padrão ou escolha outro. Proteja a chave privada com uma
frase-senha. Envie somente a chave pública (`.pub`) para a VPS.

No Linux/WSL, instale a chave para a nova conta:

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub msoadmin@IP_DA_VPS
```

Se o provedor usa uma porta diferente de 22, inclua `-p PORTA` em `ssh` e
`ssh-copy-id` e `-P PORTA` em `scp`.

No Windows PowerShell, gere a chave com `ssh-keygen` como acima. Copie o arquivo
público para a conta e acrescente-o a `authorized_keys`; a conexão solicitará
a senha de `msoadmin`:

```powershell
scp "$env:USERPROFILE\.ssh\id_ed25519.pub" msoadmin@IP_DA_VPS:/home/msoadmin/id_ed25519.pub
ssh msoadmin@IP_DA_VPS "umask 077; mkdir -p ~/.ssh; cat ~/id_ed25519.pub >> ~/.ssh/authorized_keys; chmod 700 ~/.ssh; chmod 600 ~/.ssh/authorized_keys; rm ~/id_ed25519.pub"
```

Teste a conta em uma nova sessão antes de mudar a configuração do servidor:

```bash
ssh -i ~/.ssh/id_ed25519 msoadmin@IP_DA_VPS
sudo -v
```

No PowerShell, o teste equivalente é:

```powershell
ssh -i "$env:USERPROFILE\.ssh\id_ed25519" msoadmin@IP_DA_VPS
```

### Exigir chave e bloquear login SSH de root

Faça esta etapa com a sessão atual ainda aberta e somente depois que a chave
de `msoadmin` tiver funcionado em outra sessão. No servidor, confira primeiro
os arquivos existentes em `/etc/ssh/sshd_config.d/`; imagens de VPS podem ter
configurações próprias. Ubuntu lê esses arquivos a partir de
`/etc/ssh/sshd_config`.

Crie um arquivo de política local:

```bash
sudoedit /etc/ssh/sshd_config.d/00-mso-hardening.conf
```

Coloque nele:

```text
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AuthenticationMethods publickey
```

Valide a configuração antes de recarregar o serviço:

```bash
sudo sshd -t
sudo sshd -T | grep -E '^(pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|permitrootlogin|authenticationmethods) '
```

Confirme que a saída efetiva mostra chave pública habilitada e senha,
autenticação interativa e login SSH de root desabilitados, com
`authenticationmethods publickey`. Se algum valor não
corresponder, não recarregue: inspecione os arquivos em
`/etc/ssh/sshd_config.d/` e resolva a configuração que está prevalecendo.

Se a validação estiver correta, recarregue o serviço sem encerrar a sessão
atual:

```bash
sudo systemctl reload ssh
```

Abra outra sessão no computador e confirme que a chave ainda funciona:

```bash
ssh -o PreferredAuthentications=publickey -o PasswordAuthentication=no -i ~/.ssh/id_ed25519 msoadmin@IP_DA_VPS
sudo -v
```

Só feche a sessão antiga depois desse teste. Se a conexão nova falhar, use a
sessão antiga ou o console do provedor para corrigir o arquivo; valide com
`sudo sshd -t` antes de recarregar novamente. Os passos acima mantêm a porta
SSH que o provedor configurou. Se for necessário mudar essa porta, atualize
primeiro o firewall do provedor e o firewall do host, e teste a nova porta em
outra sessão antes de remover a regra antiga.
Se a VPS usa `ssh.socket`, confira `systemctl status ssh.socket` e
`ss -ltnp`. Para alterar a porta com ativação por socket, valide a
configuração, execute `sudo systemctl daemon-reload` e reinicie
`ssh.socket` com o console do provedor disponível. Confira o listener real.
Use `sshd -T -C user=USUARIO,addr=IP_CLIENTE,host=HOST_CLIENTE` se houver
blocos `Match`. Use `AllowUsers` após inventariar as contas de acesso.

No Windows PowerShell, use este comando para o teste da segunda sessão:

```powershell
ssh -o PreferredAuthentications=publickey -o PasswordAuthentication=no `
  -i "$env:USERPROFILE\.ssh\id_ed25519" msoadmin@IP_DA_VPS
```

As instruções seguem o [guia oficial do OpenSSH para Ubuntu](https://ubuntu.com/server/docs/openssh-server/), que documenta chaves, permissões e arquivos de configuração do servidor.

### Configurar firewall e proteção de acesso

Revise as regras existentes no provedor e no host. Em uma VPS nova, substitua
`PORTA_SSH_ATIVA` pela porta efetiva antes de executar. Restrinja a origem
administrativa no provedor e no UFW quando tiver uma rede ou VPN estável.

```bash
sudo apt install ufw fail2ban unattended-upgrades
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow PORTA_SSH_ATIVA/tcp
sudo ufw enable
sudo ufw status verbose
```

Com o console e a sessão antiga abertos, confirme SSH em uma segunda sessão.
Se perder acesso após habilitar UFW, volte à sessão antiga ou ao console e
restaure a regra anterior. Em um host com configuração prévia, salve as regras
e prepare rollback temporizado antes de alterar o acesso.

Configure um jail `[sshd]` em `/etc/fail2ban/jail.d/mso-sshd.local` com
`enabled = true`, `backend = systemd` e `port = PORTA_SSH_ATIVA`. Valide
com `sudo fail2ban-client -t`, reinicie o serviço e confira
`sudo fail2ban-client status sshd`. Confira IPv4/IPv6 e o backend de bloqueio.

Ative as atualizações com `sudo dpkg-reconfigure --priority=low unattended-upgrades`
e confira `sudo unattended-upgrade --dry-run --debug`. Não habilite reboot automático pelo APT.
A [rotina semanal MSO](#manutenção-semanal-de-segurança-da-vps) substitui a instalação
periódica nativa somente depois de ativada, preservando a atualização de índices.
Docker, PGDG, Redis e outras origens externas exigem revisão separada.
[Atualizações automáticas do Ubuntu](https://ubuntu.com/server/docs/how-to/software/automatic-updates/).

## 2. Copiar os scripts para a VPS

Os entrypoints dependem de `ambientes/lib.sh`. Copie também `manutencao.sh` e
o diretório `manutencao/` (unidades, política e script). Os exemplos incluem auditoria.
Para manutenção privilegiada, não execute `manutencao.sh` a partir de diretório
gravável pela conta SSH. O instalador exige um checkout root-owned e não gravável
por grupo/outros em toda a hierarquia; os arquivos instalados e as unidades também
precisam ser regulares, `root:root` e não graváveis por terceiros.

### Fonte privada para a manutenção

Exporte uma revisão verificada por `git archive`, copie o arquivo por SSH e confira
o mesmo SHA-256 localmente e na VPS. Instale primeiro a cópia em arquivo privado
root-owned, compare seu hash, extraia em um caminho novo sob `/usr/local/src` e
execute daquele checkout. Se o caminho da revisão já existir, interrompa para
comparar a árvore completa; não o reutilize automaticamente.

```bash
MSO_MAINT_REV="$(git rev-parse develop)"
MSO_MAINT_ARCHIVE="/tmp/mso-create-server-${MSO_MAINT_REV}.tar"
git archive --format=tar "$MSO_MAINT_REV" > "$MSO_MAINT_ARCHIVE"
sha256sum "$MSO_MAINT_ARCHIVE"
scp "$MSO_MAINT_ARCHIVE" admin@IP_DA_VPS:/home/admin/
```

Na VPS, compare o hash do arquivo em `/home/admin/` com o valor observado no
Mint; em seguida:

```bash
MSO_MAINT_REV='<revisao-verificada>'
MSO_MAINT_ARCHIVE="/home/admin/mso-create-server-${MSO_MAINT_REV}.tar"
MSO_MAINT_ROOT="/usr/local/src/mso-create-server/${MSO_MAINT_REV}"
sudo install -d -o root -g root -m 0755 /usr/local/src/mso-create-server
sudo mkdir -m 0755 "$MSO_MAINT_ROOT"
sudo install -o root -g root -m 0600 "$MSO_MAINT_ARCHIVE" "/root/mso-create-server-${MSO_MAINT_REV}.tar"
sudo sha256sum "/root/mso-create-server-${MSO_MAINT_REV}.tar"
sudo tar --no-same-owner --no-same-permissions -xf "/root/mso-create-server-${MSO_MAINT_REV}.tar" -C "$MSO_MAINT_ROOT"
sudo chown -R root:root "$MSO_MAINT_ROOT"
sudo find "$MSO_MAINT_ROOT" -type d -exec chmod 0755 {} +
sudo find "$MSO_MAINT_ROOT" -type f -exec chmod 0644 {} +
sudo rm -- "/root/mso-create-server-${MSO_MAINT_REV}.tar"
sudo bash "$MSO_MAINT_ROOT/manutencao.sh" --stage
```

### Cópia de apoio para uso sem privilégios

No computador, entre na pasta local deste repositório e substitua o IP:

```bash
cd /caminho/para/mso-create-server
ssh msoadmin@IP_DA_VPS 'mkdir -p /home/msoadmin/mso-create-server/ambientes'
scp README.md desenvolvimento.sh homologacao.sh producao.sh verificar.sh manutencao.sh \
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
scp ambientes/lib.sh \
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/ambientes/
scp -r manutencao msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
```

Se o repositório estiver em outro lugar, ajuste somente o caminho do `cd`.

### Cópia de apoio a partir do Windows PowerShell

Abra o PowerShell na pasta local do repositório. Troque o caminho local e o IP
pelos seus valores:

```powershell
Set-Location 'C:\caminho\para\mso-create-server'
ssh msoadmin@IP_DA_VPS "mkdir -p /home/msoadmin/mso-create-server/ambientes"
scp .\README.md .\desenvolvimento.sh .\homologacao.sh .\producao.sh .\verificar.sh .\manutencao.sh `
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
scp .\ambientes\lib.sh `
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/ambientes/
scp -r .\manutencao msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
```

O Windows 10/11 atual inclui `ssh` e `scp` como recursos OpenSSH. Se os
comandos não forem encontrados, instale o cliente OpenSSH nas Optional
Features do Windows.

## 3. Rodar o script do ambiente desejado

Conecte-se como `msoadmin` e confira os arquivos enviados:

```bash
ssh msoadmin@IP_DA_VPS
cd /home/msoadmin/mso-create-server
ls -l
```

Antes de executar com `sudo`, confira a origem do checkout e a integridade dos
arquivos. Use uma revisão verificada ou compare os SHA-256 de todos os scripts,
incluindo `ambientes/lib.sh`, com um manifesto obtido de fonte confiável
(`sha256sum -c SHA256SUMS` no destino e `Get-FileHash` para conferir no Windows).

`--check` verifica Ubuntu, systemd, espaço mínimo de 2 GiB em `/` e `/var`,
fontes APT, disponibilidade dos índices externos e conflitos do perfil. Em
dev confere a conta e os intervalos subuid/subgid; em dev/HML identifica
bancos preexistentes. O mesmo pré-voo é executado antes da instalação, sob
lock. APT valida as fontes e os pacotes, e o bootstrap confere as impressões
digitais dos keyrings Docker, PGDG e Redis.

Para guardar a saída de uma execução, use uma sessão administrativa e capture
o terminal com `script -a` em um arquivo protegido. Consulte também
`/var/log/apt/history.log`, `/var/log/apt/term.log` e o journal dos serviços.

### Desenvolvimento — Linux ou WSL

Execute como `msoadmin`, informando essa conta ao script para configurar o
daemon Docker rootless:

```bash
cd /home/msoadmin/mso-create-server
sudo env MSO_USER=msoadmin bash desenvolvimento.sh --check
sudo env MSO_USER=msoadmin bash desenvolvimento.sh
```

Depois, clone ou copie separadamente o checkout `meuSistemaOnline` para a
máquina de desenvolvimento. Na raiz dele, como `msoadmin` e sem `sudo`, rode:

```bash
export DOCKER_CONTEXT=rootless
export MSO_WSL_ROOTLESS=1
make setup
make host-setup
make bootstrap-dev
```

O script de desenvolvimento instala os pacotes do host e habilita o daemon
rootless. Ele não clona o produto nem executa os comandos `make` por você.

### Homologação — VPS

Instale uma revisão verificada em uma árvore `root:root` antes de executar os
scripts privilegiados. Use o procedimento de `git archive` da seção
“Fonte privada para a manutenção” acima e mantenha todos os arquivos desse
checkout sob `/usr/local/src/mso-create-server/<revisão>`. Depois execute:

```bash
sudo bash /usr/local/src/mso-create-server/<revisão>/homologacao.sh --check
sudo bash /usr/local/src/mso-create-server/<revisão>/homologacao.sh
```

O script instala Docker Engine/Compose, PostgreSQL 18 e Redis. Os bancos ficam
ativos somente em loopback nas portas `15432` e `16379`; o script não abre o
firewall e os containers ainda não conseguem acessá-los pelo loopback do host.
Não abra essas portas para a Internet. Antes de conectar containers, defina o
IP privado, a origem de rede dos containers, autenticação PostgreSQL/Redis,
`pg_hba.conf` e as regras restritas de firewall.

O marcador `/var/lib/mso-provision/host-data` vincula a instalação dos bancos
ao perfil desde o início. Reexecuções preservam os arquivos
`*.pre-mso-staging` e verificam os listeners ativos. Hosts provisionados por
versões antigas exigem revisão manual da propriedade dos bancos e das fontes
APT antes de uma migração. Um `policy-rc.d` temporário do MSO pode ser
recuperado pelo próprio bootstrap; políticas preexistentes de conteúdo
diferente exigem revisão manual.

SCRAM configura a geração de senhas novas no PostgreSQL. Redis em loopback
ainda aceita conexões de processos locais sem ACL da aplicação. Antes de
conectar a stack, defina usuários e ACL com segredos vindos do cofre. Avalie
sockets Unix com permissões dedicadas se os clientes suportarem, ou redes
privadas com autenticação e firewall restritos.

### Produção — VPS

Instale uma revisão verificada em uma árvore `root:root` antes de executar os
scripts privilegiados, conforme o procedimento abaixo. Depois execute:

```bash
sudo bash /usr/local/src/mso-create-server/<revisão>/producao.sh --check
sudo bash /usr/local/src/mso-create-server/<revisão>/producao.sh
```

Esse script instala somente Docker Engine/Compose e ferramentas base. Não cria
bancos, segredos, regras de firewall, serviços da aplicação ou rotinas de
backup. O checkout `meuSistemaOnline` ainda não contém um Compose de produção;
portanto, este passo **não prepara produção para receber tráfego ou dados reais**.

## 4. Verificar a VPS antes de liberar tráfego

Execute `sudo bash verificar.sh` antes e depois do bootstrap. Revise a saída
com o firewall do provedor e teste as portas de uma origem autorizada e de
uma origem externa. A auditoria lista estado observado e depende das
ferramentas instaladas no host.

- Em HML e PRD, o daemon Docker novo usa logs de até 5 arquivos de 10 MiB
  por container, `no-new-privileges`, `live-restore` e publicação padrão em
  loopback para bridges. A configuração é validada antes do primeiro start.
  Um `daemon.json` divergente exige revisão manual. Containers e redes
  existentes podem conservar sua configuração e precisam ser auditados.
- Publique apenas o Traefik com IP explícito e porta definida para cada
  ambiente. Restrinja o firewall do provedor e do host a SSH administrativo e
  à borda necessária. Abra TCP 80 para ACME HTTP-01 ou TCP 443 para TLS-ALPN-01
  se usar o desafio correspondente. DNS-01 dispensa porta de validação.
  Revise IPv4/IPv6 e encaminhamento Docker, incluindo `DOCKER-USER` para
  iptables ou regras próprias para nftables. Portas Docker publicadas podem
  contornar UFW. [Firewall e Docker](https://docs.docker.com/engine/network/packet-filtering-firewalls/).
- Revise `tcp_syncookies=1`, `icmp_echo_ignore_broadcasts=1` e desative
  aceitação de redirects nas interfaces aplicáveis (IPv4/IPv6). Valide NAT,
  VPN e bridges antes de alterar `ip_forward`. Se o Redis precisar de
  `vm.overcommit_memory=1`, avalie o impacto no host e a persistência antes
  de incluí-lo na política de sysctl.
- Configure HTTPS e headers de segurança no proxy. Use usuário sem privilégio
  nos containers quando suportado, capacidades mínimas, filesystem somente
  leitura e limites de recursos. Restrinja a API Docker usada pelo proxy.
  Valide a stack com `docker compose config --quiet`.
- Configure backups externos cifrados e automatizados e faça um teste de
  restauração isolado. Defina alertas de CPU, memória, disco, inodes e falhas
  de backup. Revise NTP e o diário de autenticação com `journalctl -u ssh`.

## Manutenção semanal de segurança da VPS

**Responsabilidade:** o `mso-create-server` mantém host, unidades e scripts;
o `mso-observability` pode consumir os resultados do journal e apresentar
falhas (integração/alerta real ainda não comprovados). Não rode GitHub Actions
nem reconstrua imagens Docker para aplicar patches do sistema operacional.

**Agendamento:** sábado, 00h00 **America/Recife** (03h00 UTC);
`OnCalendar=Sat *-*-* 00:00:00 America/Recife`, sem atraso aleatório e sem
execução atrasada por desligamento. O início só é aceito entre 00h00 e
00h14; o reboot, quando necessário, somente antes das 02h. Se houver sessão
humana, lock ocupado, falha de saúde ou conflito APT, a execução falha sem
forçar a instalação/reinicialização. Não retome automaticamente fora da janela.
Correção urgente não precisa esperar sábado: faça manutenção autorizada
separadamente.

**Instalação e ativação são etapas distintas.** Os bootstraps de HML/PRD
instalam as unidades e o runner com `--stage`, mas não ativam a rotina
enquanto a aplicação, os bancos, os serviços/túneis e os locks não forem
confirmados. A rotina nativa de segurança do Ubuntu permanece ativa até a
ativação. Em uma VPS existente, não reexecute o provisionamento inteiro:

1. Confira identidade, acesso SSH/console, backup recuperável, espaço em disco
   e as dependências `python3`, `unattended-upgrades`, `curl`, `systemd`.
2. Execute `sudo bash /usr/local/src/mso-create-server/<revisão>/manutencao.sh --stage`
   na fonte privada root-owned verificada. O instalador recusa caminhos de origem
   graváveis por terceiros, arquivos privilegiados preexistentes sem `root:root`
   e permissões seguras, unidades desviadas/drop-ins ou timers ativos/habilitados.
   `--stage` não ativa o timer nem altera APT. Crie
   `/etc/mso-maintenance/config.json`, root:root 0600, com o contrato real do
   ambiente. O arquivo `manutencao/hml.example.json` é apenas ponto de partida
   da HML de 25/12/2026, não uma configuração de produção. Não inclua segredos,
   nem copie endpoints/contas de HML para PRD.
3. Liste **todos** os locks de deploy efetivamente respeitados pelos
   publicadores. A inspeção somente leitura de 25/12/2026 confirmou o lock
   OCI do Cérebro e o lock `/home/mso-landpage/app/deploy.lock` adquirido
   pelo comando SSH restrito da Landing antes de clone/fetch/build/compose.
   A central MSO da Observabilidade é implantada manualmente, não pelo
   wrapper legado `system/deploy/mso-observability-deploy`. O publicador
   manual deve executar a operação inteira pelo wrapper
   `mso-observability/mso/with-hml-deploy-lock.py`, que adquire o mesmo lock
   OCI do Cérebro antes de qualquer renderização ou Compose. Adote-o também
   nos procedimentos canônicos de reparo/rollback que mutem a central.
   Antes de ativar, comprove a existência dos dois locks e a recusa de
   publicação durante sua aquisição pelo mantenedor, e confirme que não
   existem publicadores alternativos fora desse contrato. Só então defina
   `deployment_interlock_confirmed: true`. Sem prova, mantenha false.
   O runner adquire esses locks e o do provisionamento com `flock`
   durante toda a manutenção; não cria locks de deploy ausentes.
4. Confirme as unidades do host e dos usuários, Docker rootless com linger,
   restart policies, containers e rotas do contrato. Comprove recuperação
   em teste controlado. **Mantenha `reboot_enabled: false` até validar a
   adoção do gate persistente**: `--stage` instala o verificador root-owned
   `/usr/local/libexec/mso-maintenance/deploy-allowed.py` e o diretório
   protegido `/var/lib/mso-maintenance-gate` (root:root 0755). Antes da
   ativação, instale as versões revisadas do receptor OCI, dos scripts
   de provisionamento/seed HML do Cérebro e da Landing
   (`mso-landpage/infra/deploy/mso-hml-deploy-landing` no caminho
   root-owned já usado pela chave SSH restrita), e adote o wrapper da
   Observabilidade. Faça backup dos receptores anteriores, confira os
   diffs, os hashes e as permissões; preserve comandos restritos e
   chaves existentes. Cada publicador adquire seu lock antes de
   executar o verificador; ausência/integridade inválida do gate ou
   marcador presente recusa a publicação antes de mutações.
   Teste a recusa com fixture e em HML de forma controlada, sem disparar
   o reboot, e confirme que o bloqueio impede todos os caminhos de deploy.
   Só habilite reboot após confirmar saúde/reinício real das stacks.
   Para produção, aguarde ambiente
   real e autorização. Execute `sudo bash manutencao.sh --activate`.
   O instalador recusa arquivos divergentes, só ativa depois do preflight
   e valida a política APT efetiva. Falha de ativação reverte a política
   criada nessa tentativa, mantendo as configurações anteriores.
5. Confira `systemctl list-timers --all 'mso-maintenance*'` e
   `sudo python3 /usr/local/libexec/mso-maintenance/weekly.py --check-policy`.
   Esses comandos não são prova de uma execução semanal real.

**O que roda:** `apt-get update` com erro em qualquer índice, simulação e
execução de `unattended-upgrade` restritas à origem Ubuntu security,
sem autoremove, sem atualização de distribuição e sem reboot delegado ao
APT. O agendamento nativo pode continuar atualizando índices; o arquivo
`99zz-mso-weekly-security` define a instalação periódica como 0 para evitar
duplicação, e o runner valida a origem e a política efetiva antes de agir.
Patches externos, aplicações, imagens e migrações seguem o fluxo de release
próprio. Uma periodicidade semanal aumenta a janela sem patches em relação
ao padrão diário; para uma correção crítica, não espere pela rotina.
Monitore também a execução perdida/falha: código 0 do `unattended-upgrade`
não comprova que todos os pacotes vulneráveis foram atualizados (por exemplo,
pacotes retidos por dependências). Verifique os registros e pendências APT.

**Evidência e recuperação:** o runner verifica saúde antes e depois da
instalação (Cérebro login 200/API anônima 401, Landing e Grafana 200,
serviços e containers saudáveis com reinício automático). Se o host indicar
`/run/reboot-required`, o script só reinicia com a opção aprovada e dentro
da janela. Persiste o identificador do boot anterior em
`/var/lib/mso-maintenance-gate/reboot-pending.json` antes de solicitar
o reboot, ainda sob todos os locks. O marcador root-owned persiste mesmo
se o comando reboot falhar ou os locks forem liberados durante o shutdown;
os publicadores consultam-no sob seus respectivos locks. Ao voltar, a unidade
`mso-maintenance-postboot.service` tenta validar o novo boot e as stacks.
Só apaga o marcador após novo boot comprovado e todos os checks de saúde aprovados, sob os locks. Os registros `MSO_MAINTENANCE_OK`,
`MSO_MAINTENANCE_POSTBOOT_OK` e `MSO_MAINTENANCE_FAILED` ficam no journal:

```bash
sudo journalctl -u mso-maintenance.service -u mso-maintenance-postboot.service
sudo systemctl --failed
sudo systemctl list-timers --all 'mso-maintenance*'
```

Se falhar, não apague o marcador nem reinstale containers/bancos. Um reboot
recusado deixa o deploy inibido; verifique a causa e obtenha autorização para
reboot controlado. Após novo boot, execute novamente `sudo python3
/usr/local/libexec/mso-maintenance/weekly.py --post-boot` se necessário;
mesmo boot ou saúde reprovada não remove o marcador. Investigue o journal, confirme a versão e os serviços,
restaure acesso/serviços via console/backup se necessário. Para desativar,
pare **somente fora de execução** o timer e desabilite a unidade pós-boot,
conserve o marcador se houver validação pendente. Remova a política
`/etc/apt/apt.conf.d/99zz-mso-weekly-security` somente se for comprovadamente
idêntica ao arquivo versionado; confirme então que a configuração nativa de
segurança e o timer `apt-daily-upgrade.timer` voltaram ao estado anterior.
Não remova serviços desconhecidos nem use rollback de pacote sem análise.

**Validação local e limite:** `bash tests/bootstrap.sh` inclui fixtures
unitários da política APT, concorrência, janela Recife, falha de saúde,
reinício e pós-boot; verifica sintaxe das unidades e calcula o próximo
sábado. Nenhuma instalação, reboot, ativação ou execução real é feita no
Mint. Antes de ativar em HML, revisão independente do diff crítico, prova
de todos os locks, adoção do wrapper da Observabilidade e validação
controlada na VPS são obrigatórias. O teste de reboot manual da VPS em 25/12 não comprova o timer.

## Resumo dos scripts

| Script | Pré-requisito | Resultado |
| --- | --- | --- |
| `desenvolvimento.sh` | Ubuntu 26.04, systemd funcional e uma conta Linux existente. | Docker rootless, Compose, PostgreSQL 18 e Redis no host; depois use o Makefile do produto. |
| `homologacao.sh` | VPS Ubuntu 26.04 com `sudo`, SSH funcional e sem serviços/cluster de banco conflitantes. | Docker + Compose e PostgreSQL/Redis restritos a loopback; aplicação HML não é implantada. |
| `producao.sh` | VPS Ubuntu 26.04 com `sudo` e SSH funcional. | Docker + Compose; aplicação, banco, firewall, backup e observabilidade ainda precisam de configuração aprovada. |
| `verificar.sh` | Ubuntu com `sudo`. | Auditoria de SSH, rede, firewall, Docker, atualizações e recursos. |
| `manutencao.sh` | VPS Ubuntu 26.04, contrato e locks validados para ativação. | Instala a rotina; ativação explícita para janela semanal de segurança. |

Os scripts não alteram SSH, firewall, contas humanas, segredos de aplicação ou
deploys. O repositório `mso-observability` possui seu próprio fluxo. O legado
`mso-server-monitoring` depende de decisões de integração com Traefik/MariaDB;
nenhum deles é iniciado por estes scripts.

## Evidência de bootstrap

No checkout de revisão, rode a validação usada pelo CI, sem provisionar o host:

```bash
for script in ./*.sh ambientes/*.sh tests/*.sh; do bash -n "$script" || exit; done
bash tests/bootstrap.sh
```

O fixture usa arquivo temporário para a política de serviços e simula o
preflight; ele verifica a restauração da política e os códigos de retorno na
falha. Não execute os scripts sem `--help` ou `--check` apenas para obter uma
prova. `--check` mostra o resultado das pré-condições de um host observado;
não prova instalação, idempotência real nem restauração operante.

| Critério | Prova que permite comprovar |
| --- | --- |
| Sintaxe e rejeição de argumento inválido | Saídas de `bash -n` e do fixture, sem provisionar. |
| Recuperação simulada após falha | Mesmo fixture verifica código de retorno e restauração/remoção de `policy-rc.d` temporário. |
| Pré-condições do alvo | `--check` do perfil no alvo autorizado; registre versão do Ubuntu, perfil e resultado, sem segredos. |
| Bootstrap pronto para o perfil | Pré-condições e pós-checagens reais aprovadas; verifique listeners, daemon esperado, conexões e acessos aplicáveis. Sem ensaio real autorizado, marque `não verificado`. |

Registre cada critério como `comprovado`, `reprovado`, `não verificado` ou `não se aplica` com justificativa. Informe revisão, perfil, ambiente, comando, resultado, lacunas e recuperação realmente testada. Para correção de falha, transforme o cenário em teste repetível (ou documente a impossibilidade e o roteiro manual), mantendo a mesma entrada para comparar antes e depois. Um CI verde não autoriza rodar bootstrap contra VPS nem promove perfil ou release por si só.
