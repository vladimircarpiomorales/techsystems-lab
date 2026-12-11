#!/bin/bash
# m01 · Windows Server 2025 y el lab: salidas reales de az802-dc1 (solo lectura, no cambia nada).
# Uso: bash practica.sh   → deja cada salida en salidas/NN-nombre.txt
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}; VM=az802-dc1
n=0
paso() { # nombre comando
  n=$((n+1)); f=$(printf 'salidas/%02d-%s.txt' $n "$1")
  { echo "PS C:\\> $2"; "$PS" $VM "$2"; } > "$f" 2>&1
  echo "== $f ($(wc -l < "$f") líneas)"
}
paso version         '$PSVersionTable | Format-Table -AutoSize'
paso computerinfo    'Get-ComputerInfo | Select-Object OsName,OsVersion,OsBuildNumber,WindowsInstallationType,WindowsEditionId,CsName,CsDomain,OsArchitecture,OsTotalVisibleMemorySize | Format-List'
paso edicion-dism    'dism /online /Get-CurrentEdition'
paso ediciones-dest  'dism /online /Get-TargetEditions'
paso licencia        'cscript //nologo C:\Windows\System32\slmgr.vbs /dli'
paso features-inst   'Get-WindowsFeature | Where-Object Installed | Format-Table Name,DisplayName,FeatureType -AutoSize'
paso features-clave  'Get-WindowsFeature AD-Domain-Services,DNS,DHCP,FS-FileServer,FS-DFS-Namespace,FS-DFS-Replication,FS-Resource-Manager,Hyper-V,RSAT-AD-Tools,Windows-Server-Backup | Format-Table -AutoSize'
paso whatif-adds     'Install-WindowsFeature AD-Domain-Services -IncludeManagementTools -WhatIf'
paso capability-ssh  'Get-WindowsCapability -Online -Name OpenSSH* | Format-Table Name,State -AutoSize'
paso red             'Get-NetIPConfiguration -Detailed | Out-String -Width 120; Get-DnsClientServerAddress -AddressFamily IPv4 | Format-Table InterfaceAlias,ServerAddresses -AutoSize'
paso netadapter      'Get-NetAdapter | Format-Table Name,InterfaceDescription,Status,LinkSpeed,MacAddress -AutoSize'
paso servicios-auto  'Get-Service | Where-Object {$_.StartType -eq "Automatic" -and $_.Status -ne "Running"} | Format-Table Name,DisplayName,Status -AutoSize'
paso hora            'Get-TimeZone | Format-List Id,DisplayName; w32tm /query /status'
paso execpolicy      'Get-ExecutionPolicy -List | Format-Table -AutoSize'
paso comandos        '(Get-Command -CommandType Cmdlet,Function).Count; Get-Command -Noun WindowsFeature | Format-Table CommandType,Name,Source -AutoSize'
paso verbos          'Get-Verb | Where-Object Group -eq "Lifecycle" | Format-Table Verb,AliasPrefix,Group -AutoSize'
paso alias           'Get-Alias ls,dir,gci,cd,cat,ps,gsv,ft,fl,where,select,% ,? | Format-Table Name,Definition -AutoSize'
paso pipeline        'Get-Process | Sort-Object WS -Descending | Select-Object -First 5 Name,Id,@{n="WS_MB";e={[math]::Round($_.WS/1MB)}} | Format-Table -AutoSize'
paso getmember       'Get-Service WinRM | Get-Member -MemberType Property | Select-Object -First 12 | Format-Table Name,Definition -AutoSize'
paso winrm           'Get-Service WinRM | Format-List Name,Status,StartType; Test-WSMan localhost'
paso rename-whatif   'Rename-Computer -NewName PRUEBA -WhatIf'
paso hotfix          'Get-HotFix | Sort-Object InstalledOn | Format-Table HotFixID,Description,InstalledOn -AutoSize'
paso sconfig-existe  'Get-Command sconfig* | Format-Table CommandType,Name,Source -AutoSize; Get-Item C:\Windows\System32\SConfig* -ErrorAction SilentlyContinue | Select-Object Name'
paso firewall        'Get-NetFirewallProfile | Format-Table Name,Enabled,DefaultInboundAction,DefaultOutboundAction -AutoSize'
paso discos          'Get-Disk | Format-Table Number,FriendlyName,PartitionStyle,Size -AutoSize; Get-Volume | Where-Object DriveLetter | Format-Table DriveLetter,FileSystem,Size,SizeRemaining -AutoSize'
