# Procedimentos de validação e recuperação

## Validação e recuperação

- Em HML e produção, mantenha o Traefik em porta de host não padrão. Abra
  TCP 80 apenas para ACME HTTP-01 e TCP 443 apenas para TLS-ALPN-01. DNS-01
  dispensa porta de validação. Registre serviço, protocolo, finalidade e origem
  permitida. Confira os listeners e teste o acesso de uma origem autorizada.
- Identifique o daemon e o backend do Docker. Use `DOCKER-USER` quando o
  backend for iptables. Com nftables nativo, use regras próprias em tabelas
  separadas. Em rootless, confira os endereços e portas publicados no host.
  Evite expor a API Docker e trate acesso ao socket como acesso ao daemon.
- Em mudanças que possam cortar acesso remoto, prepare e confira a restauração
  antes de aplicar. Use rollback temporizado quando houver um mecanismo capaz
  de restaurar a configuração anterior. Cancele-o após validar outra conexão.
  Confira `ssh.socket` e os listeners efetivos se mudar a porta. Use
  `sshd -T` para conferir a política efetiva, incluindo regras condicionais
  quando aplicáveis. Avalie allowlists, forwarding e sysctl conforme as rotas,
  VPNs e túneis em uso.
- Revise atualizações de segurança, janela de reboot, horário, disco e inodes,
  rotação de logs e restauração de backups conforme o objetivo da tarefa.
  Para containers, revise privilégios, limites, healthchecks e versão das
  imagens. Valide o Compose com `docker compose config --quiet`.
- Preserve o contrato de `--check` dos scripts. Para novas operações, valide
  pré-requisitos, use fontes de pacotes verificáveis e trate falhas parciais
  e reexecuções. Quando a tarefa incluir validação dos scripts, use
  `bash -n` e ShellCheck, se disponível.
