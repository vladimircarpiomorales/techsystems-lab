#!/bin/bash
# m02 (parte 2) · DC2 como DC adicional de techsystems.internal, replicación, FSMO y RODC preparado (staged).
# Fases: bash practica-dc2.sh antes | promover | despues | fsmo | rodc
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
CRED='$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force)); $p = ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force;'
paso() { # vm fichero comando-que-se-muestra [comando-real]
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
esperar() { for i in $(seq 1 90); do "$PS" $1 'hostname' >/dev/null 2>&1 && return; sleep 5; done; echo "$1 no vuelve"; exit 1; }

case $1 in
antes)
  paso az802-dc2 20-dc2-instalar-adds 'Install-WindowsFeature AD-Domain-Services -IncludeManagementTools'
  paso az802-dc2 21-dc2-test 'Test-ADDSDomainControllerInstallation -DomainName techsystems.internal -InstallDns -Credential $c -SafeModeAdministratorPassword $p' \
       "$CRED Test-ADDSDomainControllerInstallation -DomainName techsystems.internal -InstallDns -Credential \$c -SafeModeAdministratorPassword \$p -WarningAction Continue 3>&1 | Out-String -Width 150"
  ;;
promover)
  paso az802-dc2 22-dc2-install 'Install-ADDSDomainController -DomainName techsystems.internal -InstallDns -Credential $c -SafeModeAdministratorPassword $p -NoRebootOnCompletion -Force' \
       "$CRED Install-ADDSDomainController -DomainName techsystems.internal -InstallDns -Credential \$c -SafeModeAdministratorPassword \$p -NoRebootOnCompletion -Force -WarningAction Continue 3>&1 | Out-String -Width 150"
  "$PS" az802-dc2 'Restart-Computer -Force' >/dev/null 2>&1; sleep 60; esperar az802-dc2; sleep 120
  ;;
despues)
  paso az802-dc1 23-dcs 'Get-ADDomainController -Filter * | Format-Table Name,IPv4Address,Site,IsGlobalCatalog,IsReadOnly,OperationMasterRoles -AutoSize'
  paso az802-dc1 24-replsummary 'repadmin /replsummary'
  paso az802-dc1 25-showrepl-dc2 'repadmin /showrepl DC2'
  paso az802-dc1 26-syncall 'repadmin /syncall /AdeP' 'repadmin /syncall /AdeP | Select-String -NotMatch "^\s*$"'
  paso az802-dc2 27-dc2-dns 'Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceAlias Ethernet | Format-Table InterfaceAlias,ServerAddresses -AutoSize; Get-DnsServerZone | Where-Object IsDsIntegrated | Format-Table ZoneName,ReplicationScope -AutoSize'
  paso az802-dc2 28-dc2-sysvol 'Get-SmbShare SYSVOL,NETLOGON | Format-Table Name,Path -AutoSize; dfsrmig /getglobalstate'
  paso az802-dc2 29-dc2-dcdiag 'dcdiag /q' 'dcdiag /q; "exit=$LASTEXITCODE"'
  ;;
fsmo)
  # Recién promovido DC2, a DC1 aún no le ha llegado su dNSHostName: sin esto el Move falla (salida 30a)
  [ "$2" = sinsync ] || paso az802-dc2 30-syncall-desde-dc2 'repadmin /syncall DC2 /AdeP' 'repadmin /syncall DC2 /AdeP | Select-String -NotMatch "^\s*$"'
  sleep 20
  # ps.sh corre como SYSTEM (cuenta de equipo DC1$, no Domain Admin): sin -Credential da «Access is denied» (salida 30c)
  paso az802-dc1 30b-fsmo-transferir 'Move-ADDirectoryServerOperationMasterRole -Identity DC2 -OperationMasterRole PDCEmulator,RIDMaster -Credential $c -Confirm:$false' \
       "$CRED Move-ADDirectoryServerOperationMasterRole -Identity DC2 -OperationMasterRole PDCEmulator,RIDMaster -Credential \$c -Confirm:\$false -Verbose 4>&1"
  sleep 15
  paso az802-dc1 31-fsmo-despues 'netdom query fsmo'
  paso az802-dc1 32-fsmo-ps 'Get-ADDomain | Format-List PDCEmulator,RIDMaster,InfrastructureMaster; Get-ADForest | Format-List SchemaMaster,DomainNamingMaster'
  paso az802-dc1 33-fsmo-volver 'Move-ADDirectoryServerOperationMasterRole -Identity DC1 -OperationMasterRole 0,1 -Credential $c -Confirm:$false; netdom query fsmo' \
       "$CRED Move-ADDirectoryServerOperationMasterRole -Identity DC1 -OperationMasterRole 0,1 -Credential \$c -Confirm:\$false; Start-Sleep 15; netdom query fsmo"
  ;;
rodc)
  [ "$2" = solo37 ] && { paso az802-dc1 37-rodc-krbtgt 'Get-ADUser -Filter {Name -like "krbtgt*"} | Format-Table Name,SamAccountName,Enabled -AutoSize'; exit; }
  paso az802-dc1 34-rodc-staged 'Add-ADDSReadOnlyDomainControllerAccount -DomainControllerAccountName RODC1 -DomainName techsystems.internal -SiteName Default-First-Site-Name -DelegatedAdministratorAccountName "TECHSYSTEMS\Administrator" -InstallDns' \
       "$CRED Add-ADDSReadOnlyDomainControllerAccount -DomainControllerAccountName RODC1 -DomainName techsystems.internal -SiteName Default-First-Site-Name -DelegatedAdministratorAccountName 'TECHSYSTEMS\Administrator' -InstallDns -Force -WarningAction Continue 3>&1 | Out-String -Width 150"
  paso az802-dc1 35-rodc-cuenta 'Get-ADComputer RODC1 -Properties PrimaryGroupID,msDS-RevealOnDemandGroup,msDS-NeverRevealGroup,ManagedBy | Format-List Name,DistinguishedName,PrimaryGroupID,ManagedBy,msDS-RevealOnDemandGroup,msDS-NeverRevealGroup'
  paso az802-dc1 36-rodc-prp 'Get-ADDomainControllerPasswordReplicationPolicy -Identity RODC1 -Allowed | ft Name; Get-ADDomainControllerPasswordReplicationPolicy -Identity RODC1 -Denied | ft Name'
  paso az802-dc1 37-rodc-krbtgt 'Get-ADUser -Filter {Name -like "krbtgt*"} | Format-Table Name,SamAccountName,Enabled -AutoSize'
  ;;
*) echo "uso: $0 antes|promover|despues|fsmo|rodc"; exit 1;;
esac
