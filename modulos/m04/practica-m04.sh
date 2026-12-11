#!/bin/bash
# m04 · OUs, usuarios, grupos (AGDLP), cuentas de equipo (unir SRV1/SRV2), gMSA, dMSA y delegación.
# Fases: bash practica-m04.sh ous | usuarios | grupos | equipos | gmsa | dmsa | delegacion
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
CRED='$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force)); $p = ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force;'
D='DC=techsystems,DC=internal'
paso() { # vm fichero comando-que-se-muestra [comando-real]
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
esperar() { for i in $(seq 1 90); do "$PS" $1 'hostname' >/dev/null 2>&1 && return; sleep 5; done; echo "$1 no vuelve"; exit 1; }
# Para no repetir: comando visible con $c/$p y el real con la credencial delante
pc() { paso "$1" "$2" "$3" "$CRED $3"; }

case $1 in
ous)
  paso az802-dc1 01-contenedores 'Get-ADObject -SearchBase "DC=techsystems,DC=internal" -SearchScope OneLevel -Filter * | Format-Table Name,ObjectClass -AutoSize'
  pc az802-dc1 02-crear-ous 'New-ADOrganizationalUnit -Name TechSystems -Path "DC=techsystems,DC=internal" -Credential $c
foreach ($sede in "Madrid","Valencia") {
  New-ADOrganizationalUnit -Name $sede -Path "OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
  foreach ($ou in "Usuarios","Equipos","Grupos") { New-ADOrganizationalUnit -Name $ou -Path "OU=$sede,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c }
}
New-ADOrganizationalUnit -Name Servidores -Path "OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
New-ADOrganizationalUnit -Name "Cuentas de servicio" -Path "OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
Get-ADOrganizationalUnit -SearchBase "OU=TechSystems,DC=techsystems,DC=internal" -Filter * | Sort-Object DistinguishedName | Format-Table Name,DistinguishedName -AutoSize'
  paso az802-dc1 03-protegida 'Get-ADOrganizationalUnit "OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal" -Properties ProtectedFromAccidentalDeletion | Format-List Name,ProtectedFromAccidentalDeletion'
  pc az802-dc1 04-borrar-protegida 'Remove-ADOrganizationalUnit "OU=Grupos,OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal" -Confirm:$false -Credential $c'
  ;;
usuarios)
  pc az802-dc1 05-new-aduser 'New-ADUser -Name "Lucía Romero" -GivenName Lucía -Surname Romero -SamAccountName lromero -UserPrincipalName lromero@techsystems.internal -Path "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Department Contabilidad -Title "Técnica contable" -Office Madrid -AccountPassword $p -ChangePasswordAtLogon $true -Enabled $true -Credential $c
Get-ADUser lromero -Properties Department,Title,Office,pwdLastSet,WhenCreated | Format-List Name,SamAccountName,UserPrincipalName,DistinguishedName,Enabled,Department,Title,Office,pwdLastSet,WhenCreated'
  # CSV de altas (lo crea el propio comando para que la salida sea autocontenida)
  pc az802-dc1 06-csv-import '@"
Nombre,Apellido,Usuario,Sede,Departamento
Marta,Gil,mgil,Madrid,Contabilidad
Pablo,Ortega,portega,Madrid,Soporte
Irene,Navarro,inavarro,Valencia,Contabilidad
Sergio,Ferrer,sferrer,Valencia,Comercial
Ana,Ruiz,aruiz,Valencia,Soporte
"@ | Set-Content C:\altas.csv -Encoding UTF8
Import-Csv C:\altas.csv | ForEach-Object {
  New-ADUser -Name "$($_.Nombre) $($_.Apellido)" -GivenName $_.Nombre -Surname $_.Apellido -SamAccountName $_.Usuario `
    -UserPrincipalName "$($_.Usuario)@techsystems.internal" -Department $_.Departamento -Office $_.Sede `
    -Path "OU=Usuarios,OU=$($_.Sede),OU=TechSystems,DC=techsystems,DC=internal" -AccountPassword $p -Enabled $true -Credential $c
}
Get-ADUser -Filter * -SearchBase "OU=TechSystems,DC=techsystems,DC=internal" -Properties Department,Office | Sort-Object Office,Name | Format-Table Name,SamAccountName,Department,Office -AutoSize'
  pc az802-dc1 07-plantilla-instance '$plantilla = Get-ADUser lromero -Properties Department,Office,Title
New-ADUser -Name "Jorge Peña" -SamAccountName jpena -UserPrincipalName jpena@techsystems.internal -Instance $plantilla -Path "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -AccountPassword $p -Enabled $true -Credential $c
Get-ADUser jpena -Properties Department,Office,Title | Format-List Name,Department,Office,Title'
  paso az802-dc1 08-filtros 'Get-ADUser -Filter "Department -eq '"'"'Contabilidad'"'"'" -Properties Department | Format-Table Name,Department -AutoSize
Get-ADUser -LDAPFilter "(&(objectCategory=person)(physicalDeliveryOfficeName=Valencia))" | Format-Table Name,SamAccountName -AutoSize'
  pc az802-dc1 09-set-disable 'Set-ADUser sferrer -Title "Comercial senior" -Credential $c
Disable-ADAccount sferrer -Credential $c
Search-ADAccount -AccountDisabled -UsersOnly | Format-Table Name,SamAccountName,Enabled -AutoSize'
  pc az802-dc1 10-reset-unlock 'Set-ADAccountPassword mgil -Reset -NewPassword (ConvertTo-SecureString "Nu3va.Clave" -AsPlainText -Force) -Credential $c
Set-ADUser mgil -ChangePasswordAtLogon $true -Credential $c
Unlock-ADAccount mgil -Credential $c
Get-ADUser mgil -Properties LockedOut,pwdLastSet,PasswordExpired | Format-List Name,LockedOut,pwdLastSet,PasswordExpired'
  pc az802-dc1 11-mover 'Move-ADObject (Get-ADUser aruiz).DistinguishedName -TargetPath "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
Set-ADUser aruiz -Office Madrid -Credential $c
Get-ADUser aruiz -Properties Office | Format-List DistinguishedName,Office'
  ;;
grupos)
  pc az802-dc1 12-crear-grupos '$g = "OU=Grupos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal"
New-ADGroup -Name GG-Contabilidad -GroupScope Global -GroupCategory Security -Path $g -Description "Personas de Contabilidad (las dos sedes)" -Credential $c
New-ADGroup -Name GG-Soporte -GroupScope Global -GroupCategory Security -Path $g -Description "Help desk" -Credential $c
New-ADGroup -Name DL-Contabilidad-RW -GroupScope DomainLocal -GroupCategory Security -Path $g -Description "Modificar en \\SRV1\Contabilidad" -Credential $c
New-ADGroup -Name DL-Contabilidad-RO -GroupScope DomainLocal -GroupCategory Security -Path $g -Description "Leer en \\SRV1\Contabilidad" -Credential $c
New-ADGroup -Name UG-Directivos -GroupScope Universal -GroupCategory Security -Path $g -Credential $c
New-ADGroup -Name Lista-Madrid -GroupScope Global -GroupCategory Distribution -Path $g -Credential $c
Get-ADGroup -SearchBase $g -Filter * | Format-Table Name,GroupScope,GroupCategory -AutoSize'
  pc az802-dc1 13-agdlp 'Add-ADGroupMember GG-Contabilidad -Members lromero,mgil,inavarro,jpena -Credential $c
Add-ADGroupMember GG-Soporte -Members portega,aruiz -Credential $c
Add-ADGroupMember DL-Contabilidad-RW -Members GG-Contabilidad -Credential $c
Get-ADGroupMember DL-Contabilidad-RW | Format-Table Name,objectClass -AutoSize
Get-ADGroupMember DL-Contabilidad-RW -Recursive | Format-Table Name,SamAccountName -AutoSize'
  paso az802-dc1 14-memberof 'Get-ADPrincipalGroupMembership lromero | Format-Table Name,GroupScope -AutoSize
Get-ADUser lromero -Properties MemberOf | Select-Object -ExpandProperty MemberOf'
  # Un domain local no puede meterse en un global: error real
  pc az802-dc1 15-anidar-mal 'Add-ADGroupMember GG-Soporte -Members DL-Contabilidad-RO -Credential $c'
  # Cambios de ámbito: global -> domain local directo no se puede; pasando por universal, sí
  pc az802-dc1 16-cambiar-ambito 'New-ADGroup -Name GG-Temporal -GroupScope Global -Path "OU=Grupos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
Set-ADGroup GG-Temporal -GroupScope DomainLocal -Credential $c'
  pc az802-dc1 17-cambiar-ambito-bien 'Set-ADGroup GG-Temporal -GroupScope Universal -Credential $c
Set-ADGroup GG-Temporal -GroupScope DomainLocal -Credential $c
Get-ADGroup GG-Temporal | Format-List Name,GroupScope
Remove-ADGroup GG-Temporal -Confirm:$false -Credential $c'
  paso az802-dc1 18-builtin 'Get-ADGroup -Filter "Name -like '"'"'*Admins'"'"'" | Format-Table Name,GroupScope,DistinguishedName -AutoSize
Get-ADGroupMember "Domain Admins" | Format-Table Name -AutoSize
Get-ADGroup "Account Operators" | Format-List Name,GroupScope,DistinguishedName'
  ;;
equipos)
  # Cuenta de equipo creada antes (pre-staged) en la OU Servidores y unión al dominio de SRV1 y SRV2
  paso az802-dc1 19-redircmp 'Get-ADDomain | Format-List ComputersContainer,UsersContainer'
  pc az802-dc1 20-prestage 'New-ADComputer -Name SRV1 -SamAccountName SRV1 -Path "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" -Description "Archivos (m10-m11)" -Credential $c
Get-ADComputer SRV1 | Format-List Name,DistinguishedName,Enabled'
  paso az802-srv1 21-srv1-dns 'Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object ServerAddresses | Format-Table InterfaceAlias,ServerAddresses -AutoSize; Resolve-DnsName techsystems.internal -Type SOA | Format-Table Name,PrimaryServer -AutoSize'
  pc az802-srv1 22-srv1-add-computer 'Add-Computer -DomainName techsystems.internal -Credential $c -PassThru'
  pc az802-srv2 23-srv2-add-computer 'Add-Computer -DomainName techsystems.internal -OUPath "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c -PassThru'
  "$PS" az802-srv1 'Restart-Computer -Force' >/dev/null 2>&1; "$PS" az802-srv2 'Restart-Computer -Force' >/dev/null 2>&1
  sleep 60; esperar az802-srv1; esperar az802-srv2; sleep 60
  paso az802-srv1 24-srv1-dominio 'Get-CimInstance Win32_ComputerSystem | Format-List Name,Domain,PartOfDomain; Test-ComputerSecureChannel -Verbose 4>&1'
  paso az802-dc1 25-equipos 'Get-ADComputer -Filter * -Properties OperatingSystem | Format-Table Name,DistinguishedName,OperatingSystem -AutoSize -Wrap | Out-String -Width 200'
  ;;
gmsa)
  paso az802-dc1 26-kds-antes 'Get-KdsRootKey'
  # -EffectiveTime en el pasado: solo en un lab de un DC; en producción, esperar 10 h a que replique
  pc az802-dc1 27-kds-root-key 'Add-KdsRootKey -EffectiveTime ((Get-Date).AddHours(-10))
Get-KdsRootKey | Format-List KeyId,EffectiveTime,CreationTime'
  pc az802-dc1 28-new-gmsa 'New-ADServiceAccount -Name gmsa-web -DNSHostName gmsa-web.techsystems.internal -PrincipalsAllowedToRetrieveManagedPassword SRV1$,SRV2$ -Path "OU=Cuentas de servicio,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
Get-ADServiceAccount gmsa-web -Properties DNSHostName,PrincipalsAllowedToRetrieveManagedPassword,ManagedPasswordIntervalInDays,msDS-SupportedEncryptionTypes | Format-List Name,SamAccountName,ObjectClass,DNSHostName,PrincipalsAllowedToRetrieveManagedPassword,ManagedPasswordIntervalInDays,msDS-SupportedEncryptionTypes'
  paso az802-srv1 29-srv1-rsat 'Install-WindowsFeature RSAT-AD-PowerShell'
  paso az802-srv1 30-srv1-install-gmsa 'Install-ADServiceAccount gmsa-web; Test-ADServiceAccount gmsa-web'
  paso az802-srv1 31-srv1-servicio-gmsa 'New-Service -Name AppWeb -BinaryPathName "C:\Windows\System32\svchost.exe -k netsvcs" -StartupType Manual | Out-Null
sc.exe config AppWeb obj= "TECHSYSTEMS\gmsa-web$"
Get-CimInstance Win32_Service -Filter "Name='"'"'AppWeb'"'"'" | Format-List Name,StartName,StartMode'
  # Un equipo que NO está en la lista no puede usarla
  # Antes, que DC2 (otro site) tenga ya la gMSA: si no, el error sería «Cannot find an object», no de permisos
  "$PS" az802-dc1 'repadmin /replicate DC2 DC1 DC=techsystems,DC=internal' >/dev/null
  paso az802-dc2 32-dc2-test-gmsa 'Test-ADServiceAccount gmsa-web'
  ;;
dmsa)
  # Cuenta de servicio clásica (usuario con contraseña que no caduca) que se migrará a dMSA
  pc az802-dc1 33-svc-legado 'New-ADUser -Name svc-informes -SamAccountName svc-informes -Path "OU=Cuentas de servicio,OU=TechSystems,DC=techsystems,DC=internal" -AccountPassword $p -PasswordNeverExpires $true -Enabled $true -Credential $c
Set-ADUser svc-informes -ServicePrincipalNames @{Add="HTTP/informes.techsystems.internal"} -Credential $c
Get-ADUser svc-informes -Properties ServicePrincipalNames,PasswordNeverExpires | Format-List Name,ServicePrincipalNames,PasswordNeverExpires'
  pc az802-dc1 34-new-dmsa 'New-ADServiceAccount -Name dmsa-informes -DNSHostName dmsa-informes.techsystems.internal -CreateDelegatedServiceAccount -KerberosEncryptionType AES256 -Path "OU=Cuentas de servicio,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c
Get-ADServiceAccount dmsa-informes -Properties ObjectClass,msDS-DelegatedMSAState | Format-List Name,SamAccountName,ObjectClass,msDS-DelegatedMSAState'
  # OJO: -SupersededAccount es un string y necesita el DN; con el nombre corto da «An operation error occurred» (8224): salida 35a
  pc az802-dc1 35-start-migration '$s = (Get-ADUser svc-informes).DistinguishedName
Start-ADServiceAccountMigration -Identity dmsa-informes -SupersededAccount $s -Credential $c
Get-ADServiceAccount dmsa-informes -Properties msDS-DelegatedMSAState,msDS-ManagedAccountPrecededByLink | Format-List Name,msDS-DelegatedMSAState,msDS-ManagedAccountPrecededByLink
Get-ADUser svc-informes -Properties msDS-SupersededServiceAccountState,msDS-SupersededManagedAccountLink | Format-List Name,msDS-SupersededServiceAccountState,msDS-SupersededManagedAccountLink'
  pc az802-dc1 36-complete-migration '$s = (Get-ADUser svc-informes).DistinguishedName
Complete-ADServiceAccountMigration -Identity dmsa-informes -SupersededAccount $s -Credential $c
Get-ADServiceAccount dmsa-informes -Properties msDS-DelegatedMSAState,ServicePrincipalNames | Format-List Name,msDS-DelegatedMSAState,ServicePrincipalNames
Get-ADUser svc-informes -Properties msDS-SupersededServiceAccountState,Enabled | Format-List Name,Enabled,msDS-SupersededServiceAccountState'
  ;;
delegacion)
  # Help desk: restablecer contraseñas SOLO en los usuarios de Madrid (lo que hace el Delegation of Control Wizard)
  paso az802-dc1 37-dsacls 'dsacls "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" /I:S /G "TECHSYSTEMS\GG-Soporte:CA;Reset Password;user" "TECHSYSTEMS\GG-Soporte:RPWP;pwdLastSet;user" "TECHSYSTEMS\GG-Soporte:RPWP;lockoutTime;user" | Select-String -Pattern "GG-Soporte|successfully"'
  paso az802-dc1 38-acl 'Import-Module ActiveDirectory; (Get-Acl "AD:OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").Access | Where-Object IdentityReference -like "*GG-Soporte" | Format-Table ActiveDirectoryRights,ObjectType,InheritedObjectType,InheritanceType -AutoSize'
  # Prueba con portega (de GG-Soporte): Madrid sí, Valencia no
  paso az802-dc1 39-prueba-madrid '$h = New-Object PSCredential("TECHSYSTEMS\portega",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Set-ADAccountPassword lromero -Reset -NewPassword (ConvertTo-SecureString "Otr4.Clave" -AsPlainText -Force) -Credential $h; "lromero: contraseña cambiada"'
  paso az802-dc1 40-prueba-valencia '$h = New-Object PSCredential("TECHSYSTEMS\portega",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Set-ADAccountPassword inavarro -Reset -NewPassword (ConvertTo-SecureString "Otr4.Clave" -AsPlainText -Force) -Credential $h'
  ;;
*) echo "Fases: ous | usuarios | grupos | equipos | gmsa | dmsa | delegacion"; exit 1;;
esac
