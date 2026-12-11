#!/bin/bash
# m02 (parte 1) · Promover az802-dc1 a primer DC del bosque techsystems.internal. Salidas reales en salidas/.
# Fases: bash practica-dc1.sh antes | promover | despues
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}; VM=az802-dc1
DSRM='$p = ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force;'
paso() { # fichero comando-que-se-muestra comando-real
  f="salidas/$1.txt"; { echo "PS C:\\> $2"; "$PS" $VM "${3:-$2}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
esperar() { for i in $(seq 1 90); do "$PS" $VM 'hostname' >/dev/null 2>&1 && return; sleep 5; done; echo "DC1 no vuelve"; exit 1; }

case $1 in
antes)
  paso 01-instalar-adds 'Install-WindowsFeature AD-Domain-Services -IncludeManagementTools'
  paso 02-modulo-addsdeployment 'Get-Command -Module ADDSDeployment | Format-Table CommandType,Name -AutoSize'
  paso 03-test-forest 'Test-ADDSForestInstallation -DomainName techsystems.internal -DomainNetbiosName TECHSYSTEMS -ForestMode Win2025 -DomainMode Win2025 -InstallDns -SafeModeAdministratorPassword $p' \
       "$DSRM Test-ADDSForestInstallation -DomainName techsystems.internal -DomainNetbiosName TECHSYSTEMS -ForestMode Win2025 -DomainMode Win2025 -InstallDns -SafeModeAdministratorPassword \$p -WarningAction Continue 3>&1 | Out-String -Width 150"
  ;;
promover)
  paso 04-install-forest 'Install-ADDSForest -DomainName techsystems.internal -DomainNetbiosName TECHSYSTEMS -ForestMode Win2025 -DomainMode Win2025 -InstallDns -SafeModeAdministratorPassword $p -NoRebootOnCompletion -Force' \
       "$DSRM Install-ADDSForest -DomainName techsystems.internal -DomainNetbiosName TECHSYSTEMS -ForestMode Win2025 -DomainMode Win2025 -InstallDns -SafeModeAdministratorPassword \$p -NoRebootOnCompletion -Force -WarningAction Continue 3>&1 | Out-String -Width 150"
  "$PS" $VM 'Restart-Computer -Force' >/dev/null 2>&1; sleep 60; esperar; sleep 90   # que arranquen NTDS, DNS y netlogon
  ;;
despues)
  paso 05-addomain 'Get-ADDomain | Format-List Name,DNSRoot,NetBIOSName,DomainMode,DistinguishedName,PDCEmulator,RIDMaster,InfrastructureMaster,ComputersContainer,UsersContainer'
  paso 06-adforest 'Get-ADForest | Format-List Name,ForestMode,RootDomain,Domains,Sites,SchemaMaster,DomainNamingMaster,GlobalCatalogs,UPNSuffixes'
  paso 07-fsmo-netdom 'netdom query fsmo'
  paso 08-dc 'Get-ADDomainController | Format-List Name,HostName,IPv4Address,Site,IsGlobalCatalog,IsReadOnly,OperatingSystem,OperationMasterRoles'
  paso 09-servicios-ad 'Get-Service NTDS,DNS,Netlogon,KDC,DFSR,W32Time,ADWS | Format-Table Name,DisplayName,Status,StartType -AutoSize'
  paso 10-shares 'Get-SmbShare | Format-Table Name,Path,Description -AutoSize'
  paso 11-zonas-dns 'Get-DnsServerZone | Format-Table ZoneName,ZoneType,IsDsIntegrated,IsReverseLookupZone,DynamicUpdate,ReplicationScope -AutoSize'
  paso 12-srv-ldap 'Resolve-DnsName -Type SRV _ldap._tcp.dc._msdcs.techsystems.internal | Format-Table Name,Type,Priority,Weight,Port,NameTarget -AutoSize'
  paso 13-nltest 'nltest /dsgetdc:techsystems.internal'
  paso 14-dns-cliente 'Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceAlias Ethernet | Format-Table InterfaceAlias,ServerAddresses -AutoSize; Get-DnsServerForwarder | Format-List IPAddress,UseRootHint'
  paso 15-ntds-rutas 'Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters | Format-List "DSA Database file","Database log files path","DSA Working Directory"; Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\Parameters | Format-List SysVol'
  paso 16-dcdiag 'dcdiag /q' 'dcdiag /q; "exit=$LASTEXITCODE"'
  paso 17-dcdiag-test-dns 'dcdiag /test:dns /q' 'dcdiag /test:dns /q; "exit=$LASTEXITCODE"'
  paso 18-dsrm-regkey 'Get-ItemProperty HKLM:\System\CurrentControlSet\Control\Lsa -Name DsrmAdminLogonBehavior -ErrorAction SilentlyContinue; "(sin valor = 0: DSRM solo con el DC arrancado en modo DSRM)"'
  ;;
*) echo "uso: $0 antes|promover|despues"; exit 1;;
esac
