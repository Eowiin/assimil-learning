# Installe le lanceur (lanceur.py) comme tâche planifiée Windows : il démarre avec le PC
# et attend que l'app lui demande le serveur.
#
# À lancer dans PowerShell, en administrateur, depuis n'importe quel dossier :
#   powershell -ExecutionPolicy Bypass -File \\wsl$\Ubuntu\home\<toi>\projects\lalalang\server\lanceur\installer-tache.ps1
#
# Avec un mot de passe Windows, la tâche tourne au démarrage, session ouverte ou non :
# Windows le demande et le garde chiffré, comme pour toute tâche planifiée.
# Sans mot de passe (`-SansMotDePasse`), Windows refuse ce mode ; il ouvre la session tout
# seul au démarrage, et la tâche se lance à l'ouverture de session.

param(
    # La distribution WSL du serveur. Vide : celle par défaut (`wsl -l -v` la marque d'une étoile).
    [string]$Distro = "",
    # Le dossier `server` du dépôt, vu de WSL.
    [string]$Dossier = "~/projects/lalalang/server",
    [string]$NomTache = "lalalang - lanceur du serveur",
    # Compte sans mot de passe : la tâche se lance à l'ouverture de session.
    [switch]$SansMotDePasse
)

$ErrorActionPreference = "Stop"

$arguments = @()
if ($Distro) { $arguments += @("-d", $Distro) }
$arguments += @("--cd", $Dossier, "--", "python3", "lanceur/lanceur.py")

# `conhost --headless` : pas de fenêtre de console ouverte dans la session (Windows 11).
$action = New-ScheduledTaskAction -Execute "$env:WINDIR\System32\conhost.exe" `
    -Argument ("--headless $env:WINDIR\System32\wsl.exe " + ($arguments -join " "))
# Pas de limite de durée, et un redémarrage si le lanceur tombe.
$reglages = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

$utilisateur = "$env:USERDOMAIN\$env:USERNAME"
if ($SansMotDePasse) {
    $declencheur = New-ScheduledTaskTrigger -AtLogOn -User $utilisateur
    $principal = New-ScheduledTaskPrincipal -UserId $utilisateur -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $NomTache -Action $action -Trigger $declencheur -Settings $reglages `
        -Principal $principal -Force | Out-Null
} else {
    $declencheur = New-ScheduledTaskTrigger -AtStartup
    $identite = Get-Credential -UserName $utilisateur `
        -Message "Ton mot de passe Windows, pour que le lanceur tourne même avant l'ouverture de session"
    Register-ScheduledTask -TaskName $NomTache -Action $action -Trigger $declencheur -Settings $reglages `
        -User $identite.UserName -Password $identite.GetNetworkCredential().Password -RunLevel Limited -Force | Out-Null
}

# Le lanceur sous la même adresse HTTPS que le serveur, au chemin /lanceur.
tailscale serve --bg --set-path /lanceur 8001

Start-ScheduledTask -TaskName $NomTache
Start-Sleep -Seconds 5
Write-Host "Tâche « $NomTache » installée et lancée."
Write-Host "Vérification : curl.exe http://localhost:8001/etat"
try {
    (Invoke-WebRequest -UseBasicParsing http://localhost:8001/etat).Content
} catch {
    Write-Host "Le lanceur ne répond pas encore : réessaie dans quelques secondes."
}
