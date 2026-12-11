#!/bin/bash
# m13 · Seguridad de AD: password policies y FGPP, account lockout, grupos administrativos, AdminSDHolder,
# Protected Users, authentication policies y silos, delegación, Kerberos y NTLM, endurecer los domain controllers.
# Fases: bash practica-m13.sh pwd | admins | protegidos | silos | delegacion | kerberos | ntlm | dc  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `adm1`/`adm2` = en SRV1/SRV2 como TECHSYSTEMS\Administrator. `c1` = en el cliente CLI como SYSTEM.
# `d1` = en DC1 como SYSTEM. `linux` = en el portátil (el host KVM).
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
como() { # usuario vm fichero comando: tarea programada como TECHSYSTEMS\usuario, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $4 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\Users\\Public\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$2" "$3" "$4" "Remove-Item C:\\Users\\Public\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\$1' -Password '${CLAVE:-Pa55w.rd}' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask lab-t; Start-Sleep 2
while ((Get-ScheduledTask lab-t).State -eq 'Running') { Start-Sleep 1 }
Unregister-ScheduledTask lab-t -Confirm:\$false; Get-Content C:\\Users\\Public\\lab-t.txt"; }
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
# Probar como un usuario desde CLI: net use con sus credenciales, el bloque, y borrar la conexión
U='net use * /delete /y 2>&1 | Out-Null'
d1() { paso az802-dc1 "$1" "$2" "& { $2 } *>&1 | Out-String -Width 200"; }
esperar() { # vm: espera a que el agente conteste tras un reinicio
  sleep 40; for i in $(seq 60); do timeout 20 "$PS" $1 hostname >/dev/null 2>&1 && return; sleep 10; done; echo "esperar: $1 no vuelve"; }

OU_ADM="OU=Administracion,OU=TechSystems,DC=techsystems,DC=internal"

case $1 in
pwd)
  admin 01-directiva-dominio 'Get-ADDefaultDomainPasswordPolicy | Format-List ComplexityEnabled,MinPasswordLength,PasswordHistoryCount,MaxPasswordAge,MinPasswordAge,LockoutThreshold,LockoutDuration,LockoutObservationWindow,ReversibleEncryptionEnabled'
  admin 02-cambiar-sin-gpo '$g = "C:\Windows\SYSVOL\domain\Policies\{31B2F340-016D-11D2-945F-00C04FB984F9}"   # Default Domain Policy
"--- antes:"; Select-String "LockoutBadCount|ResetLockoutCount|LockoutDuration" "$g\MACHINE\Microsoft\Windows NT\SecEdit\GptTmpl.inf" | ForEach-Object Line; Get-Content $g\GPT.INI | Select-String Version
Set-ADDefaultDomainPasswordPolicy -Identity techsystems.internal -LockoutThreshold 10 -LockoutDuration 00:10:00 -LockoutObservationWindow 00:10:00
Start-Sleep 30
"--- 30 s después (nadie ha tocado la GPO):"; Select-String "LockoutBadCount|ResetLockoutCount|LockoutDuration" "$g\MACHINE\Microsoft\Windows NT\SecEdit\GptTmpl.inf" | ForEach-Object Line; Get-Content $g\GPT.INI | Select-String Version
Get-GPO "Default Domain Policy" | Format-List ModificationTime'
  admin 03-ou-grupo-cuenta-admin "New-ADOrganizationalUnit -Name Administracion -Path 'OU=TechSystems,DC=techsystems,DC=internal'
New-ADGroup -Name GG-Admins-T0 -GroupScope Global -GroupCategory Security -Path '$OU_ADM'
\$p = ConvertTo-SecureString 'Adm1n.TechSystems.2026' -AsPlainText -Force
New-ADUser -Name 'adm-portega' -GivenName Pablo -Surname Ortega -DisplayName 'Pablo Ortega (admin T0)' -UserPrincipalName adm-portega@techsystems.internal -Path '$OU_ADM' -AccountPassword \$p -Enabled \$true
Add-ADGroupMember 'Domain Admins' -Members adm-portega
Add-ADGroupMember GG-Admins-T0 -Members adm-portega
Get-ADUser adm-portega -Properties MemberOf | Select-Object -ExpandProperty MemberOf"
  admin 04-pso-crear "New-ADFineGrainedPasswordPolicy -Name PSO-Admins -Precedence 10 -MinPasswordLength 15 -ComplexityEnabled \$true -PasswordHistoryCount 24 -MaxPasswordAge 60.00:00:00 -MinPasswordAge 1.00:00:00 -LockoutThreshold 3 -LockoutDuration 00:30:00 -LockoutObservationWindow 00:30:00 -ReversibleEncryptionEnabled \$false
New-ADFineGrainedPasswordPolicy -Name PSO-Soporte -Precedence 30 -MinPasswordLength 10 -ComplexityEnabled \$true -PasswordHistoryCount 12 -MaxPasswordAge 90.00:00:00 -MinPasswordAge 1.00:00:00 -LockoutThreshold 3 -LockoutDuration 00:15:00 -LockoutObservationWindow 00:15:00 -ReversibleEncryptionEnabled \$false
Add-ADFineGrainedPasswordPolicySubject PSO-Admins -Subjects GG-Admins-T0
Add-ADFineGrainedPasswordPolicySubject PSO-Soporte -Subjects GG-Soporte
Get-ADFineGrainedPasswordPolicy -Filter * | Format-Table Name,Precedence,MinPasswordLength,LockoutThreshold,LockoutDuration,AppliesTo -AutoSize | Out-String -Width 200"
  admin 05-pso-a-una-ou "Add-ADFineGrainedPasswordPolicySubject PSO-Soporte -Subjects 'OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal'"
  admin 06-resultante 'foreach ($u in "adm-portega","portega","mgil") { "--- $u"; Get-ADUserResultantPasswordPolicy $u | Format-List Name,Precedence,MinPasswordLength,LockoutThreshold }
"--- atributos:"; Get-ADUser portega -Properties msDS-ResultantPSO,msDS-PSOApplied | Format-List msDS-ResultantPSO,msDS-PSOApplied'
  admin 07-directa-gana 'New-ADFineGrainedPasswordPolicy -Name PSO-Excepcion -Precedence 50 -MinPasswordLength 8 -ComplexityEnabled $true -PasswordHistoryCount 5 -MaxPasswordAge 30.00:00:00 -MinPasswordAge 0 -LockoutThreshold 0 -ReversibleEncryptionEnabled $false
Add-ADFineGrainedPasswordPolicySubject PSO-Excepcion -Subjects aruiz
"aruiz (GG-Soporte -> PSO-Soporte 30; directa -> PSO-Excepcion 50):"
Get-ADUserResultantPasswordPolicy aruiz | Format-List Name,Precedence
Remove-ADFineGrainedPasswordPolicy PSO-Excepcion -Confirm:$false
"Sin la directa:"; (Get-ADUserResultantPasswordPolicy aruiz).Name'
  admin 08-clave-corta 'Set-ADAccountPassword adm-portega -Reset -NewPassword (ConvertTo-SecureString "Corta.2026x" -AsPlainText -Force)'
  c1 09a-misma-clave-mala 'net use * /delete /y 2>&1 | Out-Null
$u = [adsi]"LDAP://DC1/CN=Pablo Ortega,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal"
foreach ($i in 1..3) { net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Mala.1234 2>&1 | Out-Null; $u.RefreshCache(); "intento $i (Mala.1234): badPwdCount = $($u.badPwdCount)" }
net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully" | ForEach-Object Line
$u.RefreshCache(); "tras entrar con la buena: badPwdCount = $($u.badPwdCount)"; net use * /delete /y 2>&1 | Out-Null'
  c1 09b-claves-distintas 'net use * /delete /y 2>&1 | Out-Null
$u = [adsi]"LDAP://DC1/CN=Pablo Ortega,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal"
foreach ($p in "Mala.1111","Mala.2222","Mala.3333") { net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega $p 2>&1 | Out-Null; $u.RefreshCache(); "con $p : badPwdCount = $($u.badPwdCount)" }
"--- con la clave BUENA:"; net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully|locked" | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null'
  admin 10-quien-y-donde 'Search-ADAccount -LockedOut | Format-Table SamAccountName,LockedOut -AutoSize
Get-ADUser portega -Server DC1 -Properties LockedOut,badPwdCount,lockoutTime,AccountLockoutTime | Format-List LockedOut,badPwdCount,AccountLockoutTime
Get-WinEvent -FilterHashtable @{LogName="Security";Id=4740} -MaxEvents 1 | Format-List TimeCreated,Id,Message'
  admin 11-desbloquear 'Unlock-ADAccount portega; (Get-ADUser portega -Properties LockedOut).LockedOut'
  c1 12-ya-entra 'net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully" | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null'
  ;;
admins)
  admin 13-grupos-privilegiados 'foreach ($g in "Enterprise Admins","Schema Admins","Domain Admins","Administrators","Account Operators","Server Operators","Backup Operators","Print Operators","DnsAdmins","Group Policy Creator Owners","Protected Users") {
  $m = Get-ADGroupMember $g | ForEach-Object SamAccountName
  "{0,-28} {1,-12} {2}" -f $g, (Get-ADGroup $g).GroupScope, ($m -join ", ") }'
  admin 14-admincount 'Get-ADObject -LDAPFilter "(adminCount=1)" | Format-Table Name,ObjectClass -AutoSize
"--- adm-portega (en Domain Admins desde hace un rato):"
Get-ADUser adm-portega -Properties adminCount,nTSecurityDescriptor | Format-List adminCount,@{n="HerenciaCortada";e={$_.nTSecurityDescriptor.AreAccessRulesProtected}}'
  admin 15-sdprop-a-mano '$r = [adsi]"LDAP://DC1/RootDSE"; $r.Put("runProtectAdminGroupsTask",1); $r.SetInfo(); Start-Sleep 15
Get-ADUser adm-portega -Properties adminCount,nTSecurityDescriptor | Format-List adminCount,@{n="HerenciaCortada";e={$_.nTSecurityDescriptor.AreAccessRulesProtected}}'
  como portega az802-cli 16-soporte-resetea '([adsi]"LDAP://DC1/CN=Jorge Peña,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").Invoke("SetPassword","Pa55w.rd.2026"); if ($?) { "jpena: contraseña cambiada por portega"'
  admin 17-jpena-a-backup-operators 'Add-ADGroupMember "Backup Operators" -Members jpena
$r = [adsi]"LDAP://DC1/RootDSE"; $r.Put("runProtectAdminGroupsTask",1); $r.SetInfo(); Start-Sleep 15
Get-ADUser jpena -Properties adminCount,nTSecurityDescriptor | Format-List adminCount,@{n="HerenciaCortada";e={$_.nTSecurityDescriptor.AreAccessRulesProtected}}'
  como portega az802-cli 18-soporte-ya-no '([adsi]"LDAP://DC1/CN=Jorge Peña,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").Invoke("SetPassword","Pa55w.rd.2027"); if ($?) { "jpena: contraseña cambiada por portega" }'
  admin 19-sale-del-grupo-y-sigue 'Remove-ADGroupMember "Backup Operators" -Members jpena -Confirm:$false
$r = [adsi]"LDAP://DC1/RootDSE"; $r.Put("runProtectAdminGroupsTask",1); $r.SetInfo(); Start-Sleep 15
"jpena en grupos protegidos: " + ((Get-ADUser jpena -Properties MemberOf).MemberOf -match "Backup").Count
Get-ADUser jpena -Properties adminCount,nTSecurityDescriptor | Format-List adminCount,@{n="HerenciaCortada";e={$_.nTSecurityDescriptor.AreAccessRulesProtected}}'
  admin 20-arreglar-huerfano 'Set-ADUser jpena -Clear adminCount
dsacls "CN=Jorge Peña,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" /P:N | Select-Object -Last 1
Get-ADUser jpena -Properties adminCount,nTSecurityDescriptor | Format-List adminCount,@{n="HerenciaCortada";e={$_.nTSecurityDescriptor.AreAccessRulesProtected}}'
  como portega az802-cli 21-soporte-otra-vez '([adsi]"LDAP://DC1/CN=Jorge Peña,OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").Invoke("SetPassword","Pa55w.rd.2028"); if ($?) { "jpena: contraseña cambiada por portega" }'
  admin 22-adminsdholder 'Import-Module ActiveDirectory; $h = "CN=AdminSDHolder,CN=System,DC=techsystems,DC=internal"
(Get-Acl "AD:$h").Access | Group-Object IdentityReference | Sort-Object Name | Format-Table Count,Name -AutoSize
"--- dSHeuristics (vacío = valores por defecto):"; (Get-ADObject "CN=Directory Service,CN=Windows NT,CN=Services,CN=Configuration,DC=techsystems,DC=internal" -Properties dSHeuristics).dSHeuristics'
  admin 23a-ttl-sin-pam 'Get-ADOptionalFeature "Privileged Access Management Feature" | Format-List Name,EnabledScopes
Add-ADGroupMember "Schema Admins" -Members adm-portega -MemberTimeToLive (New-TimeSpan -Minutes 2)'
  admin 23b-activar-pam 'Enable-ADOptionalFeature "Privileged Access Management Feature" -Scope ForestOrConfigurationSet -Target techsystems.internal -Confirm:$false
Get-ADOptionalFeature "Privileged Access Management Feature" | Format-List Name,EnabledScopes'
  admin 23c-miembro-temporal 'Add-ADGroupMember "Schema Admins" -Members adm-portega -MemberTimeToLive (New-TimeSpan -Minutes 2)
Get-ADGroup "Schema Admins" -Properties member -ShowMemberTimeToLive | Select-Object -ExpandProperty member'
  admin 24-ttl-caducado '"Esperando 150 s..."; Start-Sleep 150
Get-ADGroup "Schema Admins" -Properties member -ShowMemberTimeToLive | Select-Object -ExpandProperty member'
  ;;
protegidos)
  A=Adm1n.TechSystems.2026
  admin 25-logs-dc 'foreach ($l in "ProtectedUserFailures-DomainController","ProtectedUserSuccesses-DomainController","AuthenticationPolicyFailures-DomainController") {
  wevtutil sl "Microsoft-Windows-Authentication/$l" /e:true; Get-WinEvent -ListLog "Microsoft-Windows-Authentication/$l" | Format-Table LogName,IsEnabled -AutoSize -HideTableHeaders }'
  CLAVE=$A como adm-portega az802-cli 26a-antes-tgt 'klist | Select-String "krbtgt" -Context 0,6 | Out-String; klist tgt | Select-String "EndTime|RenewUntil|KeyType|Session Key"'
  c1 26b-antes-ntlm "net use * /delete /y 2>&1 | Out-Null
\"--- por IP (NTLM):\"; net use \\\\192.168.80.21\\IPC\$ /user:TECHSYSTEMS\\adm-portega $A 2>&1 | Select-String 'error|successfully' | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null"
  admin 27-a-protected-users 'Add-ADGroupMember "Protected Users" -Members adm-portega
Get-ADGroupMember "Protected Users" | Format-Table SamAccountName -AutoSize'
  CLAVE=$A como adm-portega az802-cli 28a-despues-tgt 'klist tgt | Select-String "StartTime|EndTime|RenewUntil|KeyType|Session Key"'
  c1 28b-despues-ntlm "net use * /delete /y 2>&1 | Out-Null
\"--- por IP (NTLM):\"; net use \\\\192.168.80.21\\IPC\$ /user:TECHSYSTEMS\\adm-portega $A 2>&1 | Select-String 'error|successfully' | ForEach-Object Line
\"--- por nombre (Kerberos):\"; net use \\\\SRV1.techsystems.internal\\IPC\$ /user:TECHSYSTEMS\\adm-portega $A 2>&1 | Select-String 'error|successfully' | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null"
  admin 29-eventos-pu 'Get-WinEvent "Microsoft-Windows-Authentication/ProtectedUserFailures-DomainController" -MaxEvents 2 | Format-List TimeCreated,Id,Message
Get-WinEvent "Microsoft-Windows-Authentication/ProtectedUserSuccesses-DomainController" -MaxEvents 1 | Format-List TimeCreated,Id,Message'
  ;;
silos)
  A=Adm1n.TechSystems.2026
  admin 30-gpo-armado 'New-GPO TS-Kerberos-Armado -Comment "Claims, compound authentication y Kerberos armoring (FAST)" | Out-Null
Set-GPRegistryValue -Name TS-Kerberos-Armado -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\KDC\Parameters" -ValueName EnableCbacAndArmor -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name TS-Kerberos-Armado -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\KDC\Parameters" -ValueName CbacAndArmorLevel -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name TS-Kerberos-Armado -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\Kerberos\Parameters" -ValueName EnableCbacAndArmor -Type DWord -Value 1 | Out-Null
New-GPLink -Name TS-Kerberos-Armado -Target "OU=Domain Controllers,DC=techsystems,DC=internal" | Out-Null
New-GPLink -Name TS-Kerberos-Armado -Target "OU=TechSystems,DC=techsystems,DC=internal" | Out-Null
(Get-GPOReport -Name TS-Kerberos-Armado -ReportType Xml) -match "Links" | Out-Null
Get-GPRegistryValue -Name TS-Kerberos-Armado -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\KDC\Parameters" | Format-Table ValueName,Value -AutoSize
Get-GPRegistryValue -Name TS-Kerberos-Armado -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\Kerberos\Parameters" | Format-Table ValueName,Value -AutoSize'
  admin 31-policy-y-silo 'New-ADAuthenticationPolicy AP-Tier0 -Description "Admins T0: TGT de 2 h y solo desde equipos del silo" -UserTGTLifetimeMins 120 -UserAllowedToAuthenticateFrom "O:SYG:SYD:(XA;OICI;CR;;;WD;(@USER.ad://ext/AuthenticationSilo == `"Silo-Tier0`"))" -Enforce
New-ADAuthenticationPolicySilo Silo-Tier0 -Description "Tier 0: DC1, DC2, SRV1 y sus admins" -UserAuthenticationPolicy AP-Tier0 -Enforce
foreach ($c in "adm-portega","DC1$","DC2$","SRV1$") {
  Grant-ADAuthenticationPolicySiloAccess Silo-Tier0 -Account (Get-ADObject -LDAPFilter "(sAMAccountName=$c)")
  Set-ADAccountAuthenticationPolicySilo (Get-ADObject -LDAPFilter "(sAMAccountName=$c)") -AuthenticationPolicySilo Silo-Tier0 }
Get-ADAuthenticationPolicy AP-Tier0 | Format-List Name,Enforce,UserTGTLifetimeMins,UserAllowedToAuthenticateFrom
Get-ADAuthenticationPolicySilo Silo-Tier0 | Format-List Name,Enforce,UserAuthenticationPolicy,Members'
  for v in az802-dc1 az802-dc2 az802-srv1 az802-cli; do
    paso $v 32-gpupdate-${v#az802-} 'gpupdate /target:computer /force | Select-Object -Last 2; klist purge -li 0x3e7 | Select-Object -Last 1
Get-ItemProperty "HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System\Kerberos\Parameters" -ErrorAction SilentlyContinue | Format-List EnableCbacAndArmor'
  done
  CLAVE=$A como adm-portega az802-srv1 33a-desde-srv1 'klist tgt | Select-String "StartTime|EndTime|RenewUntil"'
  CLAVE=$A como adm-portega az802-cli 33b-desde-cli 'klist tgt | Select-String "StartTime|EndTime|RenewUntil"; whoami'
  c1 33c-netuse-desde-cli "net use * /delete /y 2>&1 | Out-Null
net use \\\\SRV1.techsystems.internal\\IPC\$ /user:TECHSYSTEMS\\adm-portega $A 2>&1 | Select-String 'error|successfully|restriction|sign' | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null"
  admin 34-eventos-silo 'Get-WinEvent "Microsoft-Windows-Authentication/AuthenticationPolicyFailures-DomainController" -MaxEvents 1 | Format-List TimeCreated,Id,Message'
  ;;
delegacion)
  A=Adm1n.TechSystems.2026
  DH='Invoke-Command -ComputerName SRV1 { "en SRV1 como $(whoami)"; Get-ChildItem \\DC2\SYSVOL -ErrorAction Stop | Select-Object -ExpandProperty Name } 2>&1 | Out-String'
  admin 35-auditar-delegacion '"--- Unconstrained (TrustedForDelegation), sin contar los DC:"
Get-ADComputer -Filter {TrustedForDelegation -eq $true -and PrimaryGroupID -ne 516} | Format-Table Name -AutoSize
"--- Constrained (msDS-AllowedToDelegateTo):"
Get-ADObject -LDAPFilter "(msDS-AllowedToDelegateTo=*)" -Properties msDS-AllowedToDelegateTo | Format-Table Name,msDS-AllowedToDelegateTo -AutoSize
"--- RBCD (msDS-AllowedToActOnBehalfOfOtherIdentity):"
Get-ADObject -LDAPFilter "(msDS-AllowedToActOnBehalfOfOtherIdentity=*)" | Format-Table Name -AutoSize
"--- Cuentas sensibles (no delegables):"
Get-ADUser -Filter {AccountNotDelegated -eq $true} | Format-Table SamAccountName -AutoSize'
  admin 36-unconstrained-srv2 'Set-ADComputer SRV2 -TrustedForDelegation $true
Get-ADComputer -Filter {TrustedForDelegation -eq $true -and PrimaryGroupID -ne 516} | Format-Table Name,DistinguishedName -AutoSize
Get-ADComputer SRV2 -Properties userAccountControl | Format-List Name,userAccountControl
Set-ADComputer SRV2 -TrustedForDelegation $false; "SRV2: unconstrained quitado"'
  admin 37a-double-hop-sin-nada "$DH"
  admin 37b-constrained 'Set-ADComputer SRV1 -Add @{"msDS-AllowedToDelegateTo" = "cifs/DC2.techsystems.internal","cifs/DC2"}
Get-ADComputer SRV1 -Properties msDS-AllowedToDelegateTo,TrustedToAuthForDelegation | Format-List Name,msDS-AllowedToDelegateTo,TrustedToAuthForDelegation
Invoke-Command -ComputerName SRV1 { klist purge -li 0x3e7 | Select-Object -Last 1 }'
  admin 37c-double-hop-constrained "$DH"
  CLAVE=$A como adm-portega az802-dc1 38a-protected-no-delega "$DH"
  admin 38b-sensible 'Set-ADUser Administrator -AccountNotDelegated $true; klist purge | Out-Null
'"$DH"'
Set-ADUser Administrator -AccountNotDelegated $false; "Administrator vuelve a ser delegable"'
  admin 39-limpiar 'Set-ADComputer SRV1 -Clear msDS-AllowedToDelegateTo
Get-ADComputer SRV1 -Properties msDS-AllowedToDelegateTo | Format-List Name,msDS-AllowedToDelegateTo'
  ;;
kerberos)
  admin 40-politica-kerberos 'Select-String -Path "C:\Windows\SYSVOL\domain\Policies\{31B2F340-016D-11D2-945F-00C04FB984F9}\MACHINE\Microsoft\Windows NT\SecEdit\GptTmpl.inf" -Pattern "Max|TicketValidate" | ForEach-Object Line'
  admin 41-svc-con-spn 'New-ADUser svc-web -Path "OU=Cuentas de servicio,OU=TechSystems,DC=techsystems,DC=internal" -AccountPassword (ConvertTo-SecureString "Svc.Web.TechSystems.2026" -AsPlainText -Force) -Enabled $true -ServicePrincipalNames "HTTP/web.techsystems.internal"
Get-ADUser svc-web -Properties servicePrincipalName,msDS-SupportedEncryptionTypes,KerberosEncryptionType | Format-List servicePrincipalName,msDS-SupportedEncryptionTypes,KerberosEncryptionType
"--- cuentas de usuario con SPN (candidatas a Kerberoasting):"
Get-ADUser -LDAPFilter "(servicePrincipalName=*)" -Properties servicePrincipalName | Format-Table SamAccountName,servicePrincipalName -AutoSize'
  c1 42a-ticket-svc-web 'klist purge | Out-Null; klist get HTTP/web.techsystems.internal | Select-String "Server:|KerbTicket|Session Key"'
  admin 42b-solo-aes 'Set-ADUser svc-web -KerberosEncryptionType AES128,AES256
Get-ADUser svc-web -Properties msDS-SupportedEncryptionTypes,KerberosEncryptionType | Format-List msDS-SupportedEncryptionTypes,KerberosEncryptionType'
  c1 42c-ticket-otra-vez 'klist purge | Out-Null; klist get HTTP/web.techsystems.internal | Select-String "Server:|KerbTicket|Session Key"'
  admin 43-tipos-en-4769 '$e = Get-WinEvent -FilterHashtable @{LogName="Security";Id=4769} -MaxEvents 500
"Eventos 4769 mirados: $($e.Count)"
$e | ForEach-Object { ([xml]$_.ToXml()).Event.EventData.Data | Where-Object Name -eq TicketEncryptionType | ForEach-Object "#text" } | Group-Object | Format-Table Count,Name -AutoSize
"--- los de svc-web:"
$e | Where-Object { $_.Message -match "svc-web" } | Select-Object -First 3 | ForEach-Object { $d = ([xml]$_.ToXml()).Event.EventData.Data; "{0}  {1}  tipo {2}" -f $_.TimeCreated, ($d | Where-Object Name -eq ServiceName)."#text", ($d | Where-Object Name -eq TicketEncryptionType)."#text" }'
  admin 44-krbtgt-reset '$k = Get-ADUser krbtgt -Properties PasswordLastSet,msDS-KeyVersionNumber
"Antes:   PasswordLastSet {0}  kvno {1}" -f $k.PasswordLastSet, $k."msDS-KeyVersionNumber"
$c = -join ((33..126) | Get-Random -Count 32 | ForEach-Object { [char]$_ })
Set-ADAccountPassword krbtgt -Reset -NewPassword (ConvertTo-SecureString $c -AsPlainText -Force)
$k = Get-ADUser krbtgt -Properties PasswordLastSet,msDS-KeyVersionNumber
"Después: PasswordLastSet {0}  kvno {1}" -f $k.PasswordLastSet, $k."msDS-KeyVersionNumber"
repadmin /syncall DC1 /AdeP | Select-Object -Last 1
"En DC2: kvno " + (Get-ADUser krbtgt -Server DC2 -Properties msDS-KeyVersionNumber)."msDS-KeyVersionNumber"'
  admin 44b-krbtgt-rodc 'Get-ADUser -LDAPFilter "(sAMAccountName=krbtgt*)" -Properties msDS-KeyVersionNumber,PasswordLastSet,msDS-KrbTgtLinkBl | Format-List SamAccountName,msDS-KeyVersionNumber,PasswordLastSet,msDS-KrbTgtLinkBl'
  c1 45-tickets-siguen 'klist purge | Out-Null; klist get HTTP/web.techsystems.internal | Select-String "Server:|KerbTicket"; "--- gpupdate (necesita tickets nuevos):"; gpupdate /target:computer | Select-String "completed|failed|successfully" | ForEach-Object Line'
  ;;
ntlm)
  admin 46-auditar-ntlm-dc 'New-GPO TS-DC-NTLM -Comment "Auditar NTLM en el dominio" | Out-Null
Set-GPRegistryValue -Name TS-DC-NTLM -Key "HKLM\System\CurrentControlSet\Services\Netlogon\Parameters" -ValueName AuditNTLMInDomain -Type DWord -Value 7 | Out-Null
New-GPLink -Name TS-DC-NTLM -Target "OU=Domain Controllers,DC=techsystems,DC=internal" | Out-Null
gpupdate /target:computer /force | Select-Object -Last 1
Get-ItemProperty HKLM:\System\CurrentControlSet\Services\Netlogon\Parameters | Format-List AuditNTLMInDomain'
  h1 47-auditar-ntlm-srv1 'Set-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa\MSV1_0 -Name AuditReceivingNTLMTraffic -Value 2 -Type DWord
Get-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa\MSV1_0 | Format-List AuditReceivingNTLMTraffic,RestrictReceivingNTLMTraffic,NtlmMinServerSec'
  c1 48-generar-ntlm 'net use * /delete /y 2>&1 | Out-Null
"--- por IP:"; net use \\192.168.80.21\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully" | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null'
  admin 49a-evento-dc 'Start-Sleep 5; Get-WinEvent Microsoft-Windows-NTLM/Operational -MaxEvents 1 | Format-List TimeCreated,Id,Message'
  h1 49b-evento-srv1 'Get-WinEvent Microsoft-Windows-NTLM/Operational -MaxEvents 1 | Format-List TimeCreated,Id,Message'
  h1 50-restringir-srv1 'Set-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa\MSV1_0 -Name RestrictReceivingNTLMTraffic -Value 2 -Type DWord
Get-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa\MSV1_0 | Format-List RestrictReceivingNTLMTraffic'
  c1 51-ntlm-denegado 'net use * /delete /y 2>&1 | Out-Null
"--- por IP (NTLM):"; net use \\192.168.80.21\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully" | ForEach-Object Line
"--- por nombre (Kerberos):"; net use \\SRV1.techsystems.internal\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd 2>&1 | Select-String "error|successfully" | ForEach-Object Line
net use * /delete /y 2>&1 | Out-Null'
  h1 52-evento-bloqueo 'Get-WinEvent Microsoft-Windows-NTLM/Operational -MaxEvents 1 | Format-List TimeCreated,Id,Message
Set-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa\MSV1_0 -Name RestrictReceivingNTLMTraffic -Value 0 -Type DWord; "SRV1 vuelve a aceptar NTLM (sigue auditando)"'
  for v in az802-dc1 az802-srv1 az802-cli; do
    paso $v 53-lmcompat-${v#az802-} '"LmCompatibilityLevel: " + (Get-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa -Name LmCompatibilityLevel -ErrorAction SilentlyContinue).LmCompatibilityLevel + " (vacío = no definido, valor por defecto)"'
  done
  ;;
dc)
  admin 54-ldap-registro 'Invoke-Command DC1,DC2 { $p = Get-ItemProperty HKLM:\System\CurrentControlSet\Services\NTDS\Parameters
  [pscustomobject]@{DC=$env:COMPUTERNAME; LDAPServerIntegrity=$p.LDAPServerIntegrity; LDAPServerEnforceIntegrity=$p.LDAPServerEnforceIntegrity; LdapEnforceChannelBinding=$p.LdapEnforceChannelBinding} } | Format-Table DC,LDAPServerIntegrity,LDAPServerEnforceIntegrity,LdapEnforceChannelBinding -AutoSize'
  c1 55-simple-bind 'Add-Type -AssemblyName System.DirectoryServices.Protocols
$cred = New-Object System.Net.NetworkCredential("portega@techsystems.internal","Pa55w.rd")
"--- simple bind en claro (389, sin firma):"
$l = New-Object System.DirectoryServices.Protocols.LdapConnection "DC1.techsystems.internal:389"; $l.AuthType = "Basic"
try { $l.Bind($cred); "OK: bind aceptado" } catch { $_.Exception.InnerException.Message; $_.Exception.Message }
"--- Negotiate con firma:"
$l = New-Object System.DirectoryServices.Protocols.LdapConnection "DC1.techsystems.internal:389"; $l.AuthType = "Negotiate"; $l.SessionOptions.Signing = $true; $l.SessionOptions.Sealing = $true
try { $l.Bind($cred); "OK: bind aceptado" } catch { $_.Exception.Message }'
  admin 56-spooler-dc 'Invoke-Command DC1,DC2 { Get-Service Spooler | Select-Object @{n="DC";e={$env:COMPUTERNAME}},Status,StartType } | Format-Table DC,Status,StartType -AutoSize
Invoke-Command DC1,DC2 { Stop-Service Spooler -Force; Set-Service Spooler -StartupType Disabled; Get-Service Spooler | Select-Object @{n="DC";e={$env:COMPUTERNAME}},Status,StartType } | Format-Table DC,Status,StartType -AutoSize'
  admin 57-smb-firma-dc 'Invoke-Command DC1,DC2,SRV1 { Get-SmbServerConfiguration | Select-Object @{n="Equipo";e={$env:COMPUTERNAME}},RequireSecuritySignature,EnableSMB1Protocol } | Format-Table Equipo,RequireSecuritySignature,EnableSMB1Protocol -AutoSize'
  admin 58-quien-entra-en-dc 'secedit /export /cfg C:\Users\Public\dc-derechos.inf /areas USER_RIGHTS | Out-Null
Select-String "SeInteractiveLogonRight|SeRemoteInteractiveLogonRight|SeBackupPrivilege|SeDenyNetworkLogonRight" C:\Users\Public\dc-derechos.inf | ForEach-Object {
  $n, $v = $_.Line -split " = "; "{0}: {1}" -f $n, ((($v -split ",") | ForEach-Object { $s = $_.TrimStart("*"); try { (New-Object Security.Principal.SecurityIdentifier $s).Translate([Security.Principal.NTAccount]).Value } catch { $s } }) -join ", ") }
Remove-Item C:\Users\Public\dc-derechos.inf'
  admin 59-estado-final 'Get-ADDefaultDomainPasswordPolicy | Format-List LockoutThreshold
Get-ADFineGrainedPasswordPolicy -Filter * | Format-Table Name,Precedence,AppliesTo -AutoSize | Out-String -Width 200
Get-ADAuthenticationPolicySilo -Filter * | Format-Table Name,Enforce -AutoSize
Get-ADGroupMember "Protected Users" | Format-Table SamAccountName -AutoSize
Get-GPO -All | Where-Object DisplayName -in "TS-Kerberos-Armado","TS-DC-NTLM" | Format-Table DisplayName,GpoStatus -AutoSize'
  ;;
esac
