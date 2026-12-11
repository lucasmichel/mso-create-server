# Criar e preparar servidores MSO

O perfil especialista para manutenção dos hosts está em
`.codex/agents/mso-linux-platform.toml`; a skill associada fica em
`.agents/skills/mso-linux-platform/SKILL.md`. A área de trabalho OpenCode tem
uma definição correspondente em `../.opencode/agents/mso-linux-platform.md`.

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
```

Valide a configuração antes de recarregar o serviço:

```bash
sudo sshd -t
sudo sshd -T | grep -E '^(pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|permitrootlogin) '
```

Confirme que a saída efetiva mostra chave pública habilitada e senha,
autenticação interativa e login SSH de root desabilitados. Se algum valor não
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

No Windows PowerShell, use este comando para o teste da segunda sessão:

```powershell
ssh -o PreferredAuthentications=publickey -o PasswordAuthentication=no `
  -i "$env:USERPROFILE\.ssh\id_ed25519" msoadmin@IP_DA_VPS
```

As instruções seguem o [guia oficial do OpenSSH para Ubuntu](https://ubuntu.com/server/docs/openssh-server/), que documenta chaves, permissões e arquivos de configuração do servidor.

## 2. Copiar os scripts para a VPS

Os entrypoints dependem de `ambientes/lib.sh`; copie também esse arquivo. Os
exemplos abaixo enviam apenas o README, os três scripts e o helper.

### A partir de Linux ou WSL

No computador, entre na pasta local deste repositório e substitua o IP:

```bash
cd "/home/softluc/Área de trabalho/Projetos/MSO/mso-create-server/mso-create-server"
ssh msoadmin@IP_DA_VPS 'mkdir -p /home/msoadmin/mso-create-server/ambientes'
scp README.md desenvolvimento.sh homologacao.sh producao.sh \
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
scp ambientes/lib.sh \
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/ambientes/
```

Se o repositório estiver em outro lugar, ajuste somente o caminho do `cd`.

### A partir do Windows PowerShell

Abra o PowerShell na pasta local do repositório. Troque o caminho local e o IP
pelos seus valores:

```powershell
Set-Location 'C:\caminho\para\mso-create-server'
ssh msoadmin@IP_DA_VPS "mkdir -p /home/msoadmin/mso-create-server/ambientes"
scp .\README.md .\desenvolvimento.sh .\homologacao.sh .\producao.sh `
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/
scp .\ambientes\lib.sh `
  msoadmin@IP_DA_VPS:/home/msoadmin/mso-create-server/ambientes/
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

Cada script aceita `--check`, que confirma o sistema operacional sem instalar
pacotes. Depois de revisar o pré-voo, rode o script sem essa opção. `sudo`
solicitará a senha de `msoadmin` quando necessário.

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

Execute o pré-voo e depois o provisionamento:

```bash
cd /home/msoadmin/mso-create-server
sudo bash homologacao.sh --check
sudo bash homologacao.sh
```

O script instala Docker Engine/Compose, PostgreSQL 18 e Redis. Os bancos ficam
ativos somente em loopback nas portas `15432` e `16379`; o script não abre o
firewall e os containers ainda não conseguem acessá-los pelo loopback do host.
Não abra essas portas para a Internet. Antes de conectar containers, defina o
IP privado, a origem de rede dos containers, autenticação PostgreSQL/Redis,
`pg_hba.conf` e as regras restritas de firewall.

O script aborta se encontrar PostgreSQL ou Redis ativos ou outro cluster
PostgreSQL. Isso protege serviços e dados existentes; revise o servidor antes
de continuar, sem parar ou apagar esses dados para forçar a instalação.

### Produção — VPS

Execute:

```bash
cd /home/msoadmin/mso-create-server
sudo bash producao.sh --check
sudo bash producao.sh
```

Esse script instala somente Docker Engine/Compose e ferramentas base. Não cria
bancos, segredos, regras de firewall, serviços da aplicação ou rotinas de
backup. O checkout `meuSistemaOnline` ainda não contém um Compose de produção;
portanto, este passo **não prepara produção para receber tráfego ou dados reais**.

## Resumo dos scripts

| Script | Pré-requisito | Resultado |
| --- | --- | --- |
| `desenvolvimento.sh` | Ubuntu 26.04, systemd funcional e uma conta Linux existente. | Docker rootless, Compose, PostgreSQL 18 e Redis no host; depois use o Makefile do produto. |
| `homologacao.sh` | VPS Ubuntu 26.04 com `sudo`, SSH funcional e sem serviços/cluster de banco conflitantes. | Docker + Compose e PostgreSQL/Redis restritos a loopback; aplicação HML não é implantada. |
| `producao.sh` | VPS Ubuntu 26.04 com `sudo` e SSH funcional. | Docker + Compose; aplicação, banco, firewall, backup e observabilidade ainda precisam de configuração aprovada. |

Os scripts não alteram SSH, firewall, contas humanas, segredos de aplicação ou
deploys. O repositório `mso-observability` possui seu próprio fluxo. O legado
`mso-server-monitoring` depende de decisões de integração com Traefik/MariaDB;
nenhum deles é iniciado por estes scripts.
