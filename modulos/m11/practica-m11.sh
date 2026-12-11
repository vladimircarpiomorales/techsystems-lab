#!/bin/bash
# m11 · Servicios de archivos: shares y permisos (share + NTFS, ABE, copiar/mover), SMB (cifrado, dialectos,
# firma, NTLM, limitador de autenticación), SMB over QUIC, FSRM, DFS Namespaces, DFS Replication y shadow copies.
# Fases: bash practica-m11.sh preparar | shares | smb | quic | fsrm | dfsn | dfsr | extras  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `adm1`/`adm2` = en SRV1/SRV2 como TECHSYSTEMS\Administrator. `c1` = en el cliente CLI como SYSTEM (las pruebas
# de usuario van con `net use ... /user:`). `linux` = en el portátil (el host KVM).
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
como() { # usuario vm fichero comando: tarea programada como TECHSYSTEMS\usuario, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $4 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$2" "$3" "$4" "Remove-Item C:\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\$1' -Password 'Pa55w.rd' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask lab-t; Start-Sleep 2
while ((Get-ScheduledTask lab-t).State -eq 'Running') { Start-Sleep 1 }
Unregister-ScheduledTask lab-t -Confirm:\$false; Get-Content C:\\lab-t.txt"; }
admin() { como Administrator az802-dc1 "$@"; }
adm1() { como Administrator az802-srv1 "$@"; }
adm2() { como Administrator az802-srv2 "$@"; }
linux() { # fichero comando
  [ -n "$SOLO" ] && [[ "$1" != $SOLO* ]] && return
  f="salidas/$1.txt"; { echo "lab@host:~\$ $2"; bash -c "$2"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
h1() { paso az802-srv1 "$@"; }
h2() { paso az802-srv2 "$@"; }
c1() { # en CLI como SYSTEM; errores y texto mezclados en su orden real
  paso az802-cli "$1" "$2" "& { $2 } *>&1 | Out-String -Width 200"; }
QV=${LAB_DIR:-/var/lib/libvirt/images}
# disco vm nombre tamaño: crea az802-<vm>-<nombre>.qcow2 y lo enchufa en caliente como virtio-blk (vdX) con número
# de serie <VM>-<NOMBRE>. NO por virtio-scsi: con S2D activo el storage bus del clúster se queda los discos SCSI nuevos
# (salen en Get-PhysicalDisk pero no en Get-Disk) aunque AutoPool esté a False.
disco() { f=$QV/az802-$1-$2.qcow2; virsh -c qemu:///system domblklist az802-$1 | grep -q " $f$" && return; [ -f $f ] || qemu-img create -q -f qcow2 $f $3
  ser=$(echo "$1-$2" | tr a-z A-Z); dev=$(virsh -c qemu:///system dumpxml az802-$1 | grep -o "dev='vd[a-z]'" | sort | tail -1 | grep -o "vd[a-z]")
  L=bcdefghijklmnop; n=${L:$(( $(expr index "$L" ${dev:2:1}) )):1}
  virsh -c qemu:///system attach-disk az802-$1 $f vd$n --targetbus virtio --driver qemu --subdriver qcow2 --serial $ser --live --config; }
# Probar como un usuario desde CLI: net use con sus credenciales, el bloque, y borrar la conexión
U='net use * /delete /y 2>&1 | Out-Null'

case $1 in
preparar)
  adm1 01-autopool-off 'Get-StorageSubSystem Cluster* | Get-StorageHealthSetting -Name System.Storage.PhysicalDisk.AutoPool.Enabled
Get-StorageSubSystem Cluster* | Set-StorageHealthSetting -Name System.Storage.PhysicalDisk.AutoPool.Enabled -Value False
Get-StorageSubSystem Cluster* | Get-StorageHealthSetting -Name System.Storage.PhysicalDisk.AutoPool.Enabled'
  linux 02-discos-datos 'source <(sed -n "/^QV=/,/^# Probar/p" practica-m11.sh)
disco srv1 archivos 20G; disco srv2 archivos 20G
virsh -c qemu:///system domblklist az802-srv1 | grep archivos; virsh -c qemu:///system domblklist az802-srv2 | grep archivos'
  for v in 1 2; do
  h$v 03-volumen-e-srv$v '$d = Get-Disk | Where-Object SerialNumber -eq SRV'$v'-ARCHIVOS
$d | Set-Disk -IsOffline $false; $d | Initialize-Disk -PartitionStyle GPT
$d | New-Partition -UseMaximumSize -DriveLetter E | Format-Volume -FileSystem NTFS -NewFileSystemLabel Datos | Format-Table DriveLetter,FileSystemLabel,FileSystem,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Get-StoragePool -IsPrimordial $false | Get-PhysicalDisk | Where-Object SerialNumber -like "*ARCHIVOS" | Measure-Object | Format-List Count'
  done
  admin 04-usuarios-prueba '$p = ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force
"lromero","portega","sferrer" | ForEach-Object { Set-ADAccountPassword $_ -Reset -NewPassword $p; Set-ADUser $_ -ChangePasswordAtLogon $false }
New-ADGroup -Name GG-Auditoria -GroupScope Global -Path "OU=Grupos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Description "Auditores externos (solo lectura)"
Enable-ADAccount sferrer; Add-ADGroupMember GG-Auditoria -Members sferrer; Add-ADGroupMember DL-Contabilidad-RO -Members GG-Auditoria
"lromero","portega","sferrer" | ForEach-Object { [pscustomobject]@{Usuario=$_; Enabled=(Get-ADUser $_).Enabled; Grupos=((Get-ADPrincipalGroupMembership $_ | Where-Object Name -ne "Domain Users").Name -join ", ")} } | Format-Table -AutoSize'
  ;;
shares)
  h1 05-ntfs 'New-Item -ItemType Directory E:\Compartido\Contabilidad | Out-Null
$acl = Get-Acl E:\Compartido\Contabilidad; $acl.SetAccessRuleProtection($true, $false)
foreach ($r in @(@("BUILTIN\Administrators","FullControl"),@("NT AUTHORITY\SYSTEM","FullControl"),@("TECHSYSTEMS\DL-Contabilidad-RW","Modify"),@("TECHSYSTEMS\DL-Contabilidad-RO","ReadAndExecute"))) {
  $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($r[0],$r[1],"ContainerInherit,ObjectInherit","None","Allow"))) }
Set-Acl E:\Compartido\Contabilidad $acl
"Balance 2026" | Set-Content E:\Compartido\Contabilidad\balance.txt
icacls E:\Compartido\Contabilidad'
  h1 06-share-por-defecto 'New-SmbShare -Name Contabilidad -Path E:\Compartido\Contabilidad | Format-Table Name,Path,Description -AutoSize
Get-SmbShareAccess Contabilidad | Format-Table Name,AccountName,AccessControlType,AccessRight -AutoSize'
  c1 07-lromero-solo-lee "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd
Get-Content \\\\srv1\\Contabilidad\\balance.txt
\"--- escribir:\"; Set-Content \\\\srv1\\Contabilidad\\nota.txt \"Cierre de mes\"
$U"
  h1 08-arreglar-share 'Grant-SmbShareAccess Contabilidad -AccountName "Authenticated Users" -AccessRight Full -Force | Out-Null
Revoke-SmbShareAccess Contabilidad -AccountName Everyone -Force | Out-Null
Get-SmbShareAccess Contabilidad | Format-Table Name,AccountName,AccessControlType,AccessRight -AutoSize'
  c1 09-lromero-escribe "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd
Set-Content \\\\srv1\\Contabilidad\\nota.txt \"Cierre de mes\"; Get-ChildItem \\\\srv1\\Contabilidad | Format-Table Name,Length -AutoSize
$U"
  c1 10-sferrer-y-portega "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\sferrer Pa55w.rd | Out-Null
\"--- sferrer (DL-Contabilidad-RO) lee:\"; Get-Content \\\\srv1\\Contabilidad\\balance.txt
\"--- sferrer escribe:\"; Set-Content \\\\srv1\\Contabilidad\\sferrer.txt \"hola\"
$U
net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\portega Pa55w.rd | Out-Null
\"--- portega (sin grupos) lista:\"; Get-ChildItem \\\\srv1\\Contabilidad
$U"
  h1 11-deny-explicito '$acl = Get-Acl E:\Compartido\Contabilidad
$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule("TECHSYSTEMS\lromero","Write","ContainerInherit,ObjectInherit","None","Deny")))
Set-Acl E:\Compartido\Contabilidad $acl; icacls E:\Compartido\Contabilidad | Select-String "lromero|Contabilidad-RW"'
  c1 12-deny-gana "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
\"--- lromero (Modify por grupo + Deny Write explícito):\"; Add-Content \\\\srv1\\Contabilidad\\nota.txt \"otra línea\"
Get-Content \\\\srv1\\Contabilidad\\nota.txt
$U"
  h1 13-quitar-deny '$acl = Get-Acl E:\Compartido\Contabilidad
$acl.Access | Where-Object { $_.IdentityReference -like "*lromero" } | ForEach-Object { [void]$acl.RemoveAccessRule($_) }
Set-Acl E:\Compartido\Contabilidad $acl; icacls E:\Compartido\Contabilidad | Select-String "lromero" ; "Deny quitado"'
  h1 14-departamentos '$raiz = "E:\Compartido\Departamentos"; New-Item -ItemType Directory $raiz | Out-Null
foreach ($d in @(@("Contabilidad","TECHSYSTEMS\GG-Contabilidad"),@("Soporte","TECHSYSTEMS\GG-Soporte"),@("Direccion","TECHSYSTEMS\Domain Admins"))) {
  $c = New-Item -ItemType Directory "$raiz\$($d[0])"; $acl = Get-Acl $c.FullName; $acl.SetAccessRuleProtection($true, $false)
  foreach ($q in @("BUILTIN\Administrators","NT AUTHORITY\SYSTEM",$d[1])) { $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($q,"Modify","ContainerInherit,ObjectInherit","None","Allow"))) }
  Set-Acl $c.FullName $acl }
New-SmbShare -Name Departamentos -Path $raiz -FullAccess "Authenticated Users" | Format-Table Name,Path,FolderEnumerationMode -AutoSize'
  c1 15-sin-abe "net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd | Out-Null
Get-ChildItem \\\\srv1\\Departamentos | Format-Table Name -AutoSize
\"--- entrar en Direccion:\"; Get-ChildItem \\\\srv1\\Departamentos\\Direccion
$U"
  h1 16-abe 'Set-SmbShare Departamentos -FolderEnumerationMode AccessBased -Force
Get-SmbShare Departamentos | Format-Table Name,FolderEnumerationMode -AutoSize
"--- la sesión del paso 15 sigue viva (net use /delete no la cierra) y ABE solo vale en conexiones nuevas:"
Get-SmbSession | Format-Table ClientComputerName,ClientUserName,SecondsExists -AutoSize
Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force'
  c1 17-con-abe "net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd | Out-Null
Get-ChildItem \\\\srv1\\Departamentos | Format-Table Name -AutoSize
$U"
  h1 18-copiar-mover '$o = "E:\Compartido\Contabilidad\balance.txt"
Copy-Item $o E:\Compartido\Departamentos\Soporte\copia.txt
New-Item E:\Compartido\Contabilidad\movido.txt -Value "x" | Out-Null; Move-Item E:\Compartido\Contabilidad\movido.txt E:\Compartido\Departamentos\Soporte\movido.txt
"--- copiado (hereda de Soporte):"; icacls E:\Compartido\Departamentos\Soporte\copia.txt
"--- movido en el mismo volumen (se lleva sus permisos):"; icacls E:\Compartido\Departamentos\Soporte\movido.txt'
  h1 19-share-oculto 'New-Item -ItemType Directory E:\Compartido\Instaladores | Out-Null
New-SmbShare -Name Instaladores$ -Path E:\Compartido\Instaladores -ReadAccess "Authenticated Users" -CachingMode None | Out-Null
Get-SmbShare | Format-Table Name,Path,ShareType,Special,CachingMode -AutoSize
"--- net view:"; net view \\SRV1 /all | Select-String "Disk"'
  c1 20-fichero-abierto "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
\$f = [IO.File]::Open(\"\\\\srv1\\Contabilidad\\balance.txt\",\"Open\",\"Read\",\"Read\"); \"abierto\"; Start-Sleep 25
\$f.Close(); $U" &
  sleep 10; h1 20b-get-smbsession 'Get-SmbSession | Where-Object ClientUserName -like "*lromero*" | Format-Table ClientComputerName,ClientUserName,Dialect,NumOpens -AutoSize
Get-SmbOpenFile | Where-Object ClientUserName -like "*lromero*" | Format-Table ClientComputerName,ClientUserName,Path -AutoSize'; wait
  ;;
smb)
  h1 21-config-servidor 'Get-SmbServerConfiguration | Format-List EnableSMB1Protocol,EnableSMB2Protocol,Smb2DialectMin,Smb2DialectMax,RequireSecuritySignature,EnableSecuritySignature,EncryptData,RejectUnencryptedAccess,InvalidAuthenticationDelayTimeInMs,EnableSMBQUIC,DisableCompression,AuditSmb1Access
Get-WindowsFeature FS-SMB1* | Format-Table Name,InstallState -AutoSize'
  c1 22-config-cliente 'Get-SmbClientConfiguration | Format-List RequireSecuritySignature,EnableSecuritySignature,RequireEncryption,Smb2DialectMin,Smb2DialectMax,BlockNTLM,EnableSMBQUIC,DirectoryCacheLifetime
Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol | Format-Table FeatureName,State -AutoSize'
  c1 23-conexion-firmada "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null; Get-ChildItem \\\\srv1\\Contabilidad | Out-Null
Get-SmbConnection | Format-Table ServerName,ShareName,Credential,Dialect,Signed,Encrypted -AutoSize
$U"
  h1 24-cifrar-share 'Set-SmbShare Contabilidad -EncryptData $true -Force
Get-SmbShare Contabilidad,Departamentos | Format-Table Name,EncryptData -AutoSize
Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force'
  c1 25-conexion-cifrada "net use \\\\srv1\\Contabilidad /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null; Get-ChildItem \\\\srv1\\Contabilidad | Out-Null
net use \\\\srv1\\Departamentos | Out-Null; Get-ChildItem \\\\srv1\\Departamentos | Out-Null
Get-SmbConnection | Format-Table ServerName,ShareName,Dialect,Signed,Encrypted -AutoSize
$U"
  c1 26-cliente-smb300 "Set-SmbClientConfiguration -Smb2DialectMax SMB300 -Force; Restart-Service LanmanWorkstation -Force
net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd | Out-Null
Get-SmbConnection -ServerName srv1 | Format-Table ServerName,ShareName,Dialect -AutoSize
$U"
  h1 27-servidor-min-smb311 'Set-SmbServerConfiguration -Smb2DialectMin SMB311 -Force
Get-SmbServerConfiguration | Format-List Smb2DialectMin,Smb2DialectMax
Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force'
  c1 27b-cliente-rechazado "net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd"
  h1 27c-evento-1061 'Get-WinEvent -FilterHashtable @{LogName="Microsoft-Windows-SMBServer/Operational"; Id=1061,1062} -MaxEvents 2 | Format-List TimeCreated,Id,Message'
  c1 28-trampa-none "Set-SmbClientConfiguration -Smb2DialectMax None -Force; Restart-Service LanmanWorkstation -Force
Get-ItemProperty HKLM:\\SYSTEM\\CurrentControlSet\\Services\\LanmanWorkstation\\Parameters | Format-List MaxSmb2Dialect
net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd"
  h1 28b-servidor-por-defecto 'Set-SmbServerConfiguration -Smb2DialectMin None -Force; Get-SmbServerConfiguration | Format-List Smb2DialectMin'
  c1 28c-arreglo-cliente "net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd 2>&1 | Select-Object -Last 2
\"--- quitar el valor del registro y reiniciar Workstation:\"
Remove-ItemProperty HKLM:\\SYSTEM\\CurrentControlSet\\Services\\LanmanWorkstation\\Parameters -Name MaxSmb2Dialect; Restart-Service LanmanWorkstation -Force
Get-SmbClientConfiguration | Format-List Smb2DialectMax
net use \\\\srv1\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd | Out-Null; Get-SmbConnection -ServerName srv1 | Format-Table ServerName,ShareName,Dialect -AutoSize
$U"
  h1 29-cerrar-sesiones 'Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force; "sesiones de CLI cerradas"'
  c1 29a-limitador-auth "function Probar(\$ruta, \$clave) { Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue; \$w = [Diagnostics.Stopwatch]::StartNew(); \$r = net use \$ruta /user:TECHSYSTEMS\\portega \$clave 2>&1; \$w.Stop()
  \"{0,-28} {1,-10} {2,5:N1} s  {3}\" -f \$ruta, \$clave, \$w.Elapsed.TotalSeconds, (\$r | ForEach-Object { \"\$_\" } | Where-Object { \$_ -match '^[A-Z]' -and \$_ -notmatch '^System' } | Select-Object -Last 1); net use * /delete /y 2>&1 | Out-Null }
\"--- (antes de cada intento se reinicia Workstation: si no, el cliente reutiliza la conexión y no vuelve a preguntar a SRV1)\"
\"--- por nombre (Kerberos):\"; 1..2 | ForEach-Object { Probar \\\\srv1\\Departamentos MalaClave }
\"--- por IP (NTLM):\"; 1..3 | ForEach-Object { Probar \\\\192.168.80.21\\Departamentos MalaClave }; Probar \\\\192.168.80.21\\Departamentos Pa55w.rd"
  h1 29b-eventos-551 '"hora de SRV1: {0:T}" -f (Get-Date)
Get-WinEvent -FilterHashtable @{LogName="Microsoft-Windows-SMBServer/Security"; Id=551; StartTime=(Get-Date).AddMinutes(-1)} -ErrorAction SilentlyContinue | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -AutoSize
Get-SmbServerConfiguration | Format-List InvalidAuthenticationDelayTimeInMs'
  c1 30-block-ntlm "Set-SmbClientConfiguration -BlockNTLM \$true -Force
\"--- por IP (sin SPN: tendría que ser NTLM):\"; net use \\\\192.168.80.21\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd
\"--- por nombre (Kerberos):\"; net use \\\\srv1.techsystems.internal\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd
$U; Set-SmbClientConfiguration -BlockNTLM \$false -Force; Get-SmbClientConfiguration | Format-List BlockNTLM"
  h1 31-puerto-alternativo-tcp 'New-SmbServerAlternativePort -TransportType TCP -Port 50445'
  ;;
quic)
  h1 33-certificado '$c = New-SelfSignedCertificate -DnsName srv1.techsystems.internal -CertStoreLocation Cert:\LocalMachine\My -FriendlyName "SMB over QUIC (lab m11)" -NotAfter (Get-Date).AddYears(1)
$c | Format-List Subject,DnsNameList,Thumbprint,NotAfter,@{n="EKU";e={$_.EnhancedKeyUsageList.FriendlyName -join ", "}},@{n="Clave";e={$_.PublicKey.Oid.FriendlyName + " " + $_.PublicKey.Key.KeySize}}'
  h1 34-mapping '$t = (Get-ChildItem Cert:\LocalMachine\My | Where-Object FriendlyName -eq "SMB over QUIC (lab m11)").Thumbprint
New-SmbServerCertificateMapping -Name srv1.techsystems.internal -Thumbprint $t -StoreName My -Force | Format-List Name,Subject,Thumbprint,Type,Flags,RequireClientAuthentication
Get-NetFirewallRule -DisplayGroup "File and Printer Sharing over QUIC" | Format-Table DisplayName,Enabled,Direction,Profile -AutoSize
Get-NetUDPEndpoint -LocalPort 443 | Format-Table LocalAddress,LocalPort,OwningProcess -AutoSize'
  linux 35-cliente-confia 'b64=$(${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-srv1 "[Convert]::ToBase64String((Get-ChildItem Cert:\LocalMachine\My | Where-Object FriendlyName -eq \"SMB over QUIC (lab m11)\").RawData)")
${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-cli "[IO.File]::WriteAllBytes(\"C:\srv1-quic.cer\",[Convert]::FromBase64String(\"$b64\")); Import-Certificate C:\srv1-quic.cer -CertStoreLocation Cert:\LocalMachine\Root | Format-Table Subject,Thumbprint -AutoSize"'
  h1 36-bloquear-445 'New-NetFirewallRule -DisplayName "Bloquear SMB TCP desde CLI (lab m11)" -Direction Inbound -Protocol TCP -LocalPort 445 -RemoteAddress 192.168.80.50 -Action Block | Format-Table DisplayName,Action,Enabled -AutoSize
Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force'
  c1 37-tcp-bloqueado "Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue
Test-NetConnection srv1.techsystems.internal -Port 445 -WarningAction SilentlyContinue | Format-List RemoteAddress,RemotePort,TcpTestSucceeded
\$t = Get-Date; net use \\\\srv1.techsystems.internal\\Departamentos /user:TECHSYSTEMS\\portega Pa55w.rd; Start-Sleep 2
Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-SMBClient/Connectivity'; StartTime=\$t} | Where-Object Message -match 'srv1' | Sort-Object TimeCreated,RecordId | Format-Table Id,@{n='Evento';e={(\$_.Message -split \"\`n\" | Select-String '^[A-Z]|Error:|Server address|Server socket|Connection type')[0..2] -join ' | '}} -Wrap
$U"
  c1 38-por-quic "New-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -TransportType QUIC -UserName TECHSYSTEMS\\portega -Password Pa55w.rd | Format-Table Status,RemotePath -AutoSize
Get-ChildItem \\\\srv1.techsystems.internal\\Departamentos | Format-Table Name -AutoSize
Get-SmbConnection -ServerName srv1.techsystems.internal | Format-Table ServerName,ShareName,Dialect,Signed,Encrypted -AutoSize
(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-SMBClient/Connectivity'; Id=30830} -MaxEvents 1).Message"
  h1 39-servidor-ve-quic 'Get-SmbSession | Format-Table ClientComputerName,ClientUserName,Dialect,NumOpens -AutoSize
Get-SmbServerConfiguration | Format-List EnableSMBQUIC'
  c1 40-quitar-mapping "Remove-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -Force; Get-SmbMapping"
  h1 41-puerto-quic-alternativo 'New-SmbServerAlternativePort -TransportType QUIC -Port 5443 -EnableInstances Default -Force | Format-Table -AutoSize
New-NetFirewallRule -DisplayName "SMB over QUIC UDP 5443 (lab m11)" -Direction Inbound -Protocol UDP -LocalPort 5443 -Action Allow | Out-Null
Get-NetUDPEndpoint -LocalPort 443,5443 -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort -AutoSize'
  c1 42-cliente-quicport "Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue; \$t = Get-Date
New-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -TransportType QUIC -QuicPort 5443 -UserName TECHSYSTEMS\\portega -Password Pa55w.rd | Format-Table Status,RemotePath -AutoSize
Start-Sleep 2; Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-SMBClient/Connectivity'; StartTime=\$t} | Where-Object Message -match 'srv1' | Sort-Object TimeCreated,RecordId | Format-Table Id,@{n='Evento';e={(\$_.Message -split \"\`n\" | Select-String '^[A-Z]|Error:|Server address|Server socket|thumbprint')[0..2] -join ' | '}} -Wrap
Remove-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -Force"
  h1 43-exigir-cert-cliente 'Set-SmbServerCertificateMapping -Name srv1.techsystems.internal -RequireClientAuthentication $true -Confirm:$false
Get-SmbServerCertificateMapping | Format-List Name,Type,RequireClientAuthentication
Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50 | Close-SmbSession -Force'
  c1 44-sin-cert-cliente "Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue; \$t = Get-Date
New-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -TransportType QUIC -UserName TECHSYSTEMS\\portega -Password Pa55w.rd
Start-Sleep 2; Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-SMBClient/Connectivity'; StartTime=\$t} | Where-Object Message -match 'srv1' | Sort-Object TimeCreated,RecordId | Format-Table Id,@{n='Evento';e={(\$_.Message -split \"\`n\" | Select-String '^[A-Z]|Error:|Server address|Server socket|thumbprint')[0..2] -join ' | '}} -Wrap"
  c1 45-cert-cliente "\$c = New-SelfSignedCertificate -DnsName cli.techsystems.internal -CertStoreLocation Cert:\\LocalMachine\\My -FriendlyName 'Cliente SMB over QUIC (lab m11)' -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.2')
New-SmbClientCertificateMapping -Namespace srv1.techsystems.internal -Thumbprint \$c.Thumbprint -StoreName My | Format-List Namespace,Thumbprint,StoreName
\"SHA256 del certificado: \" + (Get-FileHash -InputStream ([IO.MemoryStream]::new(\$c.RawData)) -Algorithm SHA256).Hash"
  linux 46-grant-en-servidor 'b64=$(${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-cli "[Convert]::ToBase64String((Get-ChildItem Cert:\LocalMachine\My | Where-Object FriendlyName -like \"Cliente SMB*\").RawData)")
h=$(${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-cli "(Get-FileHash -InputStream ([IO.MemoryStream]::new((Get-ChildItem Cert:\LocalMachine\My | Where-Object FriendlyName -like \"Cliente SMB*\").RawData)) -Algorithm SHA256).Hash")
${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-srv1 "[IO.File]::WriteAllBytes(\"C:\cli-quic.cer\",[Convert]::FromBase64String(\"$b64\")); Import-Certificate C:\cli-quic.cer -CertStoreLocation Cert:\LocalMachine\Root | Format-Table Subject,Thumbprint -AutoSize
Grant-SmbClientAccessToServer -Name srv1.techsystems.internal -IdentifierType SHA256 -Identifier $h -Force | Out-Null; Get-SmbClientAccessToServer -Name srv1.techsystems.internal | Format-List Name,IdentifierType,Identifier,Access"'
  c1 47-con-cert-cliente "Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue; \$t = Get-Date
New-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -TransportType QUIC -UserName TECHSYSTEMS\\portega -Password Pa55w.rd | Format-Table Status,RemotePath -AutoSize
Start-Sleep 2; Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-SMBClient/Connectivity'; StartTime=\$t} | Where-Object Message -match 'srv1' | Sort-Object TimeCreated,RecordId | Format-Table Id,@{n='Evento';e={(\$_.Message -split \"\`n\" | Select-String '^[A-Z]|Error:|Server address|Server socket|thumbprint')[0..2] -join ' | '}} -Wrap
Remove-SmbMapping -RemotePath \\\\srv1.techsystems.internal\\Departamentos -Force"
  h1 48-dejar-como-estaba 'Set-SmbServerCertificateMapping -Name srv1.techsystems.internal -RequireClientAuthentication $false -Confirm:$false
Remove-NetFirewallRule -DisplayName "Bloquear SMB TCP desde CLI (lab m11)"
Get-SmbServerAlternativePort | Remove-SmbServerAlternativePort -Force; Remove-NetFirewallRule -DisplayName "SMB over QUIC UDP 5443 (lab m11)"
Get-SmbClientAccessToServer -Name srv1.techsystems.internal | Revoke-SmbClientAccessToServer -Force; Get-ChildItem Cert:\LocalMachine\Root | Where-Object Subject -eq "CN=cli.techsystems.internal" | Remove-Item
Get-SmbServerCertificateMapping | Format-Table Name,Type,RequireClientAuthentication -AutoSize
Get-NetFirewallRule -DisplayName "*lab m11*" -ErrorAction SilentlyContinue | Measure-Object | Format-List Count'
  ;;
fsrm)
  h1 49-instalar-fsrm 'Install-WindowsFeature FS-Resource-Manager -IncludeManagementTools | Format-Table Success,RestartNeeded,ExitCode -AutoSize
Get-WindowsFeature FS-Resource-Manager,RSAT-FSRM-Mgmt | Format-Table Name,InstallState -AutoSize
Get-Service SrmSvc | Format-Table Name,Status,StartType -AutoSize'
  h1 50-plantillas 'Get-FsrmQuotaTemplate | Format-Table Name,@{n="MB";e={$_.Size/1MB}},SoftLimit -AutoSize
$aviso = New-FsrmAction -Type Event -EventType Warning -Body "[Quota Path] al [Quota Threshold]% ([Quota Used MB] MB de [Quota Limit MB] MB)"
$umbral = New-FsrmQuotaThreshold -Percentage 85 -Action $aviso
New-FsrmQuotaTemplate -Name "TS 50 MB" -Description "Carpetas de equipo de TechSystems" -Size 50MB -Threshold $umbral | Format-List Name,Size,SoftLimit,@{n="Umbrales";e={$_.Threshold.Percentage}}'
  h1 51-cuota-dura '$m = New-Item -ItemType Directory E:\Compartido\Marketing
New-SmbShare -Name Marketing -Path $m.FullName -FullAccess "Authenticated Users" | Out-Null
icacls $m.FullName /grant "TECHSYSTEMS\Domain Users:(OI)(CI)M" | Out-Null
New-FsrmQuota -Path $m.FullName -Template "TS 50 MB" | Format-Table Path,Template,@{n="MB";e={$_.Size/1MB}},SoftLimit,MatchesTemplate -AutoSize
fsutil file createnew E:\Compartido\Marketing\video-campaña.bin 46137344
fsutil file createnew E:\Compartido\Marketing\fotos.bin 10485760
Get-FsrmQuota E:\Compartido\Marketing | Format-List Path,@{n="UsoMB";e={[math]::Round($_.Usage/1MB,1)}},@{n="LimiteMB";e={$_.Size/1MB}},@{n="PicoMB";e={[math]::Round($_.PeakUsage/1MB,1)}}'
  h1 52-eventos-cuota 'Get-WinEvent -FilterHashtable @{LogName="Application"; ProviderName="SRMSVC"; StartTime=(Get-Date).AddMinutes(-5)} | Format-Table TimeCreated,Id,LevelDisplayName,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -Wrap'
  c1 53-cliente-ve-la-cuota "net use \\\\srv1\\Marketing /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
cmd /c dir \\\\srv1\\Marketing | Select-String 'free|File\\(s\\)'
\"--- escribir 10 MB más:\"; [IO.File]::WriteAllBytes('\\\\srv1\\Marketing\\banner.bin', (New-Object byte[] 10MB))
$U"
  h1 54-cuota-blanda 'Set-FsrmQuota E:\Compartido\Marketing -SoftLimit
fsutil file createnew E:\Compartido\Marketing\fotos.bin 10485760
Get-FsrmQuota E:\Compartido\Marketing | Format-List Path,SoftLimit,MatchesTemplate,@{n="UsoMB";e={[math]::Round($_.Usage/1MB,1)}},@{n="LimiteMB";e={$_.Size/1MB}}
Set-FsrmQuota E:\Compartido\Marketing -SoftLimit:$false; Remove-Item E:\Compartido\Marketing\*.bin'
  h1 55-auto-quota 'New-Item -ItemType Directory E:\Usuarios | Out-Null
New-FsrmAutoQuota -Path E:\Usuarios -Template "100 MB Limit" | Format-Table Path,Template -AutoSize
"lromero","portega","sferrer" | ForEach-Object { New-Item -ItemType Directory "E:\Usuarios\$_" | Out-Null }
Start-Sleep 3; Get-FsrmQuota -Path "E:\Usuarios\*" | Format-Table Path,Template,@{n="MB";e={$_.Size/1MB}} -AutoSize'
  h1 56-file-groups 'Get-FsrmFileGroup | Format-Table Name,@{n="Patrones";e={($_.IncludePattern | Select-Object -First 6) -join " "}} -AutoSize
Get-FsrmFileScreenTemplate | Format-Table Name,Active,IncludeGroup -AutoSize'
  h1 57-file-screen 'New-FsrmFileScreen -Path E:\Compartido\Marketing -IncludeGroup "Audio and Video Files","Executable Files" -Active -Notification (New-FsrmAction -Type Event -EventType Warning -Body "[Source Io Owner] intentó guardar [Source File Path] en [File Screen Path]") | Format-List Path,Active,IncludeGroup
New-Item -ItemType Directory E:\Compartido\Marketing\Videos | Out-Null
New-FsrmFileScreenException -Path E:\Compartido\Marketing\Videos -IncludeGroup "Audio and Video Files" | Format-List Path,IncludeGroup'
  c1 58-screen-desde-cliente "net use \\\\srv1\\Marketing /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
\"--- cancion.mp3:\"; Set-Content \\\\srv1\\Marketing\\cancion.mp3 'x'
\"--- informe.docx:\"; Set-Content \\\\srv1\\Marketing\\informe.docx 'x'; \"ok\"
\"--- renombrar informe.docx a informe.mp3:\"; Rename-Item \\\\srv1\\Marketing\\informe.docx informe.mp3
\"--- Videos\\anuncio.mp4 (excepción):\"; Set-Content \\\\srv1\\Marketing\\Videos\\anuncio.mp4 'x'; \"ok\"
\"--- Videos\\setup.exe (la excepción solo es de audio/vídeo):\"; Set-Content \\\\srv1\\Marketing\\Videos\\setup.exe 'x'
$U"
  h1 59-eventos-screen 'Get-WinEvent -FilterHashtable @{LogName="Application"; ProviderName="SRMSVC"; StartTime=(Get-Date).AddMinutes(-3)} | Format-Table TimeCreated,Id,LevelDisplayName,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -Wrap'
  h1 60-screen-pasivo 'New-FsrmFileScreen -Path E:\Compartido\Contabilidad -Template "Monitor Executable and System Files" | Format-List Path,Template,Active,IncludeGroup
Set-Content E:\Compartido\Contabilidad\macro.bat "echo hola"; Get-ChildItem E:\Compartido\Contabilidad\macro.bat | Format-Table Name,Length -AutoSize
Start-Sleep 2; Get-WinEvent -FilterHashtable @{LogName="Application"; ProviderName="SRMSVC"; StartTime=(Get-Date).AddMinutes(-1)} | Format-Table Id,LevelDisplayName,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -Wrap
Remove-Item E:\Compartido\Contabilidad\macro.bat'
  h1 61-clasificacion 'New-FsrmClassificationPropertyDefinition -Name Confidencial -Type YesNo -Description "Contiene datos personales" | Format-Table Name,Type -AutoSize
"Nómina de Lucía Romero, DNI 12345678Z" | Set-Content E:\Compartido\Contabilidad\nomina-lromero.txt
New-FsrmClassificationRule -Name "Detectar DNI" -Property Confidencial -PropertyValue 1 -Namespace @("E:\Compartido\Contabilidad") -ClassificationMechanism "Content Classifier" -ContentRegularExpression "\b\d{8}[A-Z]\b" -ReevaluateProperty Overwrite | Format-List Name,Property,PropertyValue,Namespace,ClassificationMechanism,ContentRegularExpression
Start-FsrmClassification -Confirm:$false
do { Start-Sleep 3 } while ((Get-FsrmClassification).Status -ne "NotRunning")
Get-FsrmClassification | Format-List Status,LastError
"--- propiedades (COM Fsrm.FsrmClassificationManager):"; $cm = New-Object -ComObject Fsrm.FsrmClassificationManager
Get-ChildItem E:\Compartido\Contabilidad -File | ForEach-Object { $v = ($cm.EnumFileProperties($_.FullName, 0) | Where-Object Name -eq Confidencial).Value; [pscustomobject]@{Fichero=$_.Name; Confidencial=$v} } | Format-Table -AutoSize'
  h1 62-tarea-caducidad 'New-Item -ItemType Directory E:\Archivo | Out-Null
$cond = New-FsrmFmjCondition -Property Confidencial -Condition Equal -Value 1
$acc = New-FsrmFmjAction -Type Expiration -ExpirationFolder E:\Archivo
New-FsrmFileManagementJob -Name "Retirar confidenciales" -Namespace @("E:\Compartido\Contabilidad") -Condition $cond -Action $acc -Schedule (New-FsrmScheduledTask -Time (Get-Date "03:00") -Weekly Sunday) | Format-List Name,Namespace,@{n="Condicion";e={$_.Condition | ForEach-Object { "$($_.Property) $($_.Condition) $($_.Value)" }}},@{n="Accion";e={"$($_.Action.Type) -> $($_.Action.ExpirationFolder)"}}
Start-FsrmFileManagementJob "Retirar confidenciales" -Confirm:$false | Out-Null
do { Start-Sleep 3 } while ((Get-FsrmFileManagementJob "Retirar confidenciales").Status -ne "NotRunning")
Get-FsrmFileManagementJob "Retirar confidenciales" | Format-List Status,LastError
"--- Contabilidad:"; Get-ChildItem E:\Compartido\Contabilidad -File | Format-Table Name -AutoSize
"--- Archivo:"; Get-ChildItem E:\Archivo -Recurse -File | Format-Table FullName -AutoSize'
  h1 63-informes 'New-FsrmStorageReport -Name "Informe m11" -Namespace @("E:\Compartido","E:\Usuarios") -ReportType QuotaUsage,FilesByFileGroup,LargeFiles -LargeFileMinimum 1MB -Interactive -ReportFormat Html,Csv | Format-List Name,Status,ReportType
"--- un informe interactivo se borra solo al terminar:"
$n = 0; while ((Get-FsrmStorageReport -Name "Informe m11" -ErrorAction SilentlyContinue) -and $n -lt 60) { Start-Sleep 3; $n++ }
Get-FsrmStorageReport | Measure-Object | Format-List Count
Get-FsrmSetting | Format-List ReportLocationIncident,ReportLocationScheduled,ReportLocationOnDemand
Get-ChildItem C:\StorageReports\Interactive -File | Where-Object Name -match "QuotaUsage|FilesByType|LargeFiles" | Format-Table Name,Length -AutoSize
"--- QuotaUsage (CSV, final):"; Get-ChildItem C:\StorageReports\Interactive -Filter "QuotaUsage*.csv" | Get-Content | Select-Object -Last 6'
  ;;
dfsn)
  for v in 1 2; do
  h$v 64-instalar-dfs-srv$v 'Install-WindowsFeature FS-DFS-Namespace,FS-DFS-Replication,RSAT-DFS-Mgmt-Con | Format-Table Success,RestartNeeded,ExitCode -AutoSize
Get-WindowsFeature FS-DFS* | Format-Table Name,InstallState -AutoSize
New-Item -ItemType Directory E:\DFSRoots\Empresa,E:\Compartido\Plantillas | Out-Null
New-SmbShare -Name Empresa -Path E:\DFSRoots\Empresa -ReadAccess Everyone | Out-Null
New-SmbShare -Name Plantillas -Path E:\Compartido\Plantillas -FullAccess "Authenticated Users" | Out-Null
"Plantilla servida por $env:COMPUTERNAME" | Set-Content E:\Compartido\Plantillas\quien.txt
"Carta de $env:COMPUTERNAME" | Set-Content E:\Compartido\Plantillas\carta-$env:COMPUTERNAME.txt
Get-SmbShare Empresa,Plantillas | Format-Table Name,Path -AutoSize'
  done
  adm1 65-raiz-dominio 'New-DfsnRoot -Path \\techsystems.internal\Empresa -TargetPath \\SRV1.techsystems.internal\Empresa -Type DomainV2 -Description "Espacio de nombres de TechSystems" | Format-List Path,Type,State,TimeToLiveSec,Description
New-DfsnRootTarget -Path \\techsystems.internal\Empresa -TargetPath \\SRV2.techsystems.internal\Empresa | Out-Null
Get-DfsnRootTarget -Path \\techsystems.internal\Empresa | Format-Table Path,TargetPath,State,ReferralPriorityClass -AutoSize'
  adm1 66-carpetas 'New-DfsnFolder -Path \\techsystems.internal\Empresa\Contabilidad -TargetPath \\SRV1.techsystems.internal\Contabilidad | Out-Null
New-DfsnFolder -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV1.techsystems.internal\Plantillas -TimeToLiveSec 30 | Out-Null
New-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV2.techsystems.internal\Plantillas | Out-Null
Get-DfsnFolder -Path \\techsystems.internal\Empresa\* | Format-Table Path,State,TimeToLiveSec -AutoSize
Get-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas | Format-Table Path,TargetPath,State,ReferralPriorityClass -AutoSize
"--- en el disco de SRV1 la carpeta del namespace es un reparse point:"; Get-ChildItem E:\DFSRoots\Empresa | Format-Table Name,Attributes,LinkType -AutoSize'
  c1 67-cliente-namespace "Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue
net use \\\\techsystems.internal\\Empresa /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
Get-ChildItem \\\\techsystems.internal\\Empresa | Format-Table Name -AutoSize
Get-ChildItem \\\\techsystems.internal\\Empresa\\Plantillas | Format-Table Name -AutoSize
Get-Content \\\\techsystems.internal\\Empresa\\Plantillas\\quien.txt
Get-SmbConnection | Format-Table ServerName,ShareName,Credential -AutoSize
$U"
  adm1 68-target-offline 'Get-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas | Format-Table TargetPath,State -AutoSize
$quien = (Get-SmbSession | Where-Object ClientComputerName -eq 192.168.80.50) ; "sesiones de CLI en SRV1: $(@($quien).Count)"
Set-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV1.techsystems.internal\Plantillas -State Offline | Out-Null
Get-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas | Format-Table TargetPath,State -AutoSize'
  c1 69-cliente-va-a-srv2 "Start-Sleep 35; Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue
net use \\\\techsystems.internal\\Empresa /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null
Get-Content \\\\techsystems.internal\\Empresa\\Plantillas\\quien.txt
Get-SmbConnection | Format-Table ServerName,ShareName -AutoSize
$U"
  adm1 70-prioridad 'Set-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV1.techsystems.internal\Plantillas -State Online | Out-Null
Set-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV2.techsystems.internal\Plantillas -ReferralPriorityClass GlobalHigh | Out-Null
Get-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas | Format-Table TargetPath,State,ReferralPriorityClass,ReferralPriorityRank -AutoSize'
  c1 70b-cliente-prioridad "Start-Sleep 35; Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue
1..3 | ForEach-Object { net use \\\\techsystems.internal\\Empresa /user:TECHSYSTEMS\\lromero Pa55w.rd | Out-Null; \"intento \${_}: \" + (Get-Content \\\\techsystems.internal\\Empresa\\Plantillas\\quien.txt); $U; Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue }"
  adm1 71-abe-namespace 'Set-DfsnFolderTarget -Path \\techsystems.internal\Empresa\Plantillas -TargetPath \\SRV2.techsystems.internal\Plantillas -ReferralPriorityClass SiteCostNormal | Out-Null
Set-DfsnRoot -Path \\techsystems.internal\Empresa -EnableAccessBasedEnumeration $true | Out-Null
Grant-DfsnAccess -Path \\techsystems.internal\Empresa\Contabilidad -AccountName TECHSYSTEMS\DL-Contabilidad-RW | Out-Null
Grant-DfsnAccess -Path \\techsystems.internal\Empresa\Contabilidad -AccountName TECHSYSTEMS\DL-Contabilidad-RO | Out-Null
Get-DfsnRoot -Path \\techsystems.internal\Empresa | Format-List Path,Flags
Get-DfsnAccess -Path \\techsystems.internal\Empresa\Contabilidad | Format-Table Path,AccountName,AccessRight -AutoSize
"--- en el disco:"; icacls E:\DFSRoots\Empresa\Contabilidad'
  c1 72-abe-cliente "foreach (\$u in 'lromero','portega') { Restart-Service LanmanWorkstation -Force -WarningAction SilentlyContinue
  net use \\\\techsystems.internal\\Empresa /user:TECHSYSTEMS\\\$u Pa55w.rd | Out-Null; \"--- \$u ve:\"; (Get-ChildItem \\\\techsystems.internal\\Empresa).Name; $U }"
  admin 73-namespace-en-ad 'Get-ADObject -SearchBase "CN=Dfs-Configuration,CN=System,DC=techsystems,DC=internal" -Filter * | Format-Table Name,ObjectClass -AutoSize
Get-DfsnServerConfiguration -ComputerName SRV1 | Format-List ComputerName,LdapTimeoutSec,PreferLogonDC,EnableSiteCostedReferrals,SyncIntervalSec,UseFqdn
Get-DfsnRoot -Path \\techsystems.internal\Empresa | Format-List Path,Type,State,Flags,TimeToLiveSec,GrantAdminAccess'
  ;;
dfsr)
  adm1 74-grupo-replicacion 'New-DfsReplicationGroup -GroupName RG-Plantillas -DomainName techsystems.internal | Out-Null
New-DfsReplicatedFolder -GroupName RG-Plantillas -FolderName Plantillas -DfsnPath \\techsystems.internal\Empresa\Plantillas | Out-Null
Add-DfsrMember -GroupName RG-Plantillas -ComputerName SRV1,SRV2 | Out-Null
Add-DfsrConnection -GroupName RG-Plantillas -SourceComputerName SRV1 -DestinationComputerName SRV2 | Format-Table SourceComputerName,DestinationComputerName,Enabled -AutoSize
Set-DfsrMembership -GroupName RG-Plantillas -FolderName Plantillas -ComputerName SRV1 -ContentPath E:\Compartido\Plantillas -PrimaryMember $true -StagingPathQuotaInMB 4096 -Force | Out-Null
Set-DfsrMembership -GroupName RG-Plantillas -FolderName Plantillas -ComputerName SRV2 -ContentPath E:\Compartido\Plantillas -StagingPathQuotaInMB 4096 -Force | Out-Null
Get-DfsrMembership -GroupName RG-Plantillas | Format-Table ComputerName,ContentPath,PrimaryMember,ReadOnly,StagingPathQuotaInMB,Enabled -AutoSize
Get-DfsrConnection -GroupName RG-Plantillas | Format-Table SourceComputerName,DestinationComputerName,Enabled -AutoSize'
  adm1 75-sincronia-inicial 'Update-DfsrConfigurationFromAD -ComputerName SRV1,SRV2
$n = 0; do { Start-Sleep 10; $n++; $e = Get-WinEvent -ComputerName SRV2 -FilterHashtable @{LogName="DFS Replication"; Id=4104} -MaxEvents 1 -ErrorAction SilentlyContinue } until ($e -or $n -ge 40)
"esperado: $($n*10) s"
foreach ($s in "SRV1","SRV2") { "--- $s"; Get-WinEvent -ComputerName $s -FilterHashtable @{LogName="DFS Replication"; StartTime=(Get-Date).AddMinutes(-15)} | Where-Object Id -in 4102,4104,4112,2010,6020 | Sort-Object TimeCreated | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -Wrap }'
  h2 76-preexisting 'Get-ChildItem E:\Compartido\Plantillas | Format-Table Name -AutoSize; Get-Content E:\Compartido\Plantillas\quien.txt
"--- DfsrPrivate\PreExisting:"; Get-ChildItem E:\Compartido\Plantillas\DfsrPrivate\PreExisting -Force -Recurse -File | Format-Table Name,Length -AutoSize
Get-DfsrPreservedFiles -Path E:\Compartido\Plantillas\DfsrPrivate\PreExistingManifest.xml | Format-Table PreservedName,OriginalPath -AutoSize'
  h2 77-replica-srv2-a-srv1 '"Nueva plantilla de factura" | Set-Content E:\Compartido\Plantillas\factura.txt; "creada en SRV2 a las {0:T}" -f (Get-Date)'
  adm1 77b-llega-a-srv1 '$n=0; while (-not (Test-Path E:\Compartido\Plantillas\factura.txt) -and $n -lt 60) { Start-Sleep 2; $n++ }
"en SRV1 a las {0:T}: $(Get-Content E:\Compartido\Plantillas\factura.txt)" -f (Get-Date)
Get-DfsrBacklog -GroupName RG-Plantillas -FolderName Plantillas -SourceComputerName SRV2 -DestinationComputerName SRV1 -Verbose 4>&1 | Select-Object -Last 1
Get-DfsrState -ComputerName SRV1 | Format-Table FileName,UpdateState,Inbound -AutoSize'
  linux 78-conflicto 'PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
$PS az802-srv1 "Set-Content E:\Compartido\Plantillas\factura.txt \"Versión de SRV1\"" &
$PS az802-srv2 "Set-Content E:\Compartido\Plantillas\factura.txt \"Versión de SRV2\"" & wait; sleep 40
for s in srv1 srv2; do echo "--- $s:"; $PS az802-$s "Get-Content E:\Compartido\Plantillas\factura.txt; Get-DfsrPreservedFiles -Path E:\Compartido\Plantillas\DfsrPrivate\ConflictAndDeletedManifest.xml -ErrorAction SilentlyContinue | Format-Table PreservedName,PreservedReason,OriginalPath -AutoSize"; done'
  adm1 79-solo-lectura 'Set-DfsrMembership -GroupName RG-Plantillas -FolderName Plantillas -ComputerName SRV2 -ReadOnly $true -Force | Format-Table ComputerName,ReadOnly -AutoSize
Update-DfsrConfigurationFromAD -ComputerName SRV2; Start-Sleep 30
Get-WinEvent -ComputerName SRV2 -FilterHashtable @{LogName="DFS Replication"; StartTime=(Get-Date).AddMinutes(-1)} -ErrorAction SilentlyContinue | Format-Table Id,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -Wrap'
  h2 79b-escribir-en-srv2 'Set-Content E:\Compartido\Plantillas\prueba-srv2.txt "x"
Get-SmbShare Plantillas | Format-Table Name,Path -AutoSize'
  adm1 80-informe-salud 'New-Item -ItemType Directory C:\InformesDFSR -Force | Out-Null
Write-DfsrHealthReport -GroupName RG-Plantillas -ReferenceComputerName SRV1 -MemberComputerName SRV1,SRV2 -Path C:\InformesDFSR | Out-Null
Get-ChildItem C:\InformesDFSR | Format-Table Name,Length -AutoSize
Get-DfsrGroupSchedule -GroupName RG-Plantillas | Format-List GroupName,ScheduleType,UseUTC
Set-DfsReplicationGroup -GroupName RG-Plantillas -Description "Plantillas comunes (SRV1 escribe, SRV2 copia)" | Format-List GroupName,Description
Get-DfsrMembership -GroupName RG-Plantillas | Format-Table ComputerName,ReadOnly,PrimaryMember,ConflictAndDeletedQuotaInMB,StagingPathQuotaInMB -AutoSize'
  ;;
extras)
  h1 81-shadow-copy 'vssadmin add shadowstorage /for=E: /on=E: /maxsize=2GB | Select-String "Successfully|Error"
$r = (Get-CimClass -ClassName Win32_ShadowCopy | Invoke-CimMethod -MethodName Create -Arguments @{Volume="E:\"; Context="ClientAccessible"})
"ReturnValue: $($r.ReturnValue)"
Get-CimInstance Win32_ShadowCopy | Format-Table @{n="Creada";e={$_.InstallDate}},VolumeName,ClientAccessible,@{n="ID";e={$_.ID}} -AutoSize
vssadmin list shadowstorage | Select-String "For volume|Used|Allocated|Maximum"
"--- ahora alguien estropea balance.txt:"; "BALANCE BORRADO POR ERROR" | Set-Content E:\Compartido\Contabilidad\balance.txt; Get-Content E:\Compartido\Contabilidad\balance.txt'
  h1 82-restaurar-de-la-sombra '$s = Get-CimInstance Win32_ShadowCopy | Sort-Object InstallDate | Select-Object -First 1
"shadow copy de las {0:T}: {1}" -f $s.InstallDate, $s.DeviceObject
cmd /c mklink /d C:\Sombra "$($s.DeviceObject)\"
"--- balance.txt en la shadow copy:"; Get-Content C:\Sombra\Compartido\Contabilidad\balance.txt
Copy-Item C:\Sombra\Compartido\Contabilidad\balance.txt E:\Compartido\Contabilidad\balance.txt -Force
"--- restaurado:"; Get-Content E:\Compartido\Contabilidad\balance.txt
cmd /c rmdir C:\Sombra'
  ;;
esac
