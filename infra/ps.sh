#!/bin/bash
# Ejecuta PowerShell dentro de una VM del lab con el agente QEMU y muestra la salida real.
# Uso: ./ps.sh az802-dc1 'Get-ComputerInfo | Select OsName'
N=$1; shift; C="virsh -c qemu:///system"
B64=$(printf '%s' "[Console]::OutputEncoding=[Text.Encoding]::UTF8; \$ProgressPreference='SilentlyContinue'; $*" | iconv -t UTF-16LE | base64 -w0)
PID=$($C qemu-agent-command --timeout 30 $N "{\"execute\":\"guest-exec\",\"arguments\":{\"path\":\"powershell.exe\",\"arg\":[\"-NoProfile\",\"-NonInteractive\",\"-OutputFormat\",\"Text\",\"-EncodedCommand\",\"$B64\"],\"capture-output\":true}}" | python3 -c 'import json,sys;print(json.load(sys.stdin)["return"]["pid"])') || exit 1
F=0  # fallos seguidos del agente: con la VM muy cargada tarda más de 5 s en contestar
while :; do
  R=$($C qemu-agent-command --timeout 30 $N "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$PID}}" 2>/dev/null) || { F=$((F+1)); [ $F -ge 6 ] && { echo "ps.sh: se perdió el agente de $N (¿reinicio?)" >&2; exit 1; }; sleep 5; continue; }; F=0
  echo "$R" | grep -q '"exited":true' && break; sleep 1
done
echo "$R" | python3 -c '
import json,sys,base64,re,html
r=json.load(sys.stdin)["return"]
for k in ("out-data","err-data"):
    if k not in r: continue
    t=base64.b64decode(r[k]).decode("utf-8","replace")
    if "#< CLIXML" in t:   # errores de PowerShell en XML -> texto normal (aunque vengan detrás de texto)
        a,b=t.split("#< CLIXML",1)
        t=a+"".join(html.unescape(m) for m in re.findall(r"<S S=.Error.>(.*?)</S>",b)).replace("_x000D__x000A_","\n")
    sys.stdout.write(t.replace("\x00","").replace("\r",""))
sys.exit(r.get("exitcode",0))'
