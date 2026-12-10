param(
    [string]$PsqlPath = 'psql',
    [string]$Connection = 'service=mtap_local',
    [ValidateSet('install', 'migrate')]
    [string]$Mode = 'migrate'
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$firstMigration = Join-Path $projectRoot 'sql/migrations/V0001__init_schemas.sql'
$secondMigration = Join-Path $projectRoot 'sql/migrations/V0002__init_common.sql'
$firstChecksum = (Get-FileHash -LiteralPath $firstMigration -Algorithm SHA256).Hash.ToLowerInvariant()
$secondChecksum = (Get-FileHash -LiteralPath $secondMigration -Algorithm SHA256).Hash.ToLowerInvariant()
$platformMigration = Join-Path $projectRoot 'sql/migrations/V0003__init_platform.sql'
$platformChecksum = (Get-FileHash -LiteralPath $platformMigration -Algorithm SHA256).Hash.ToLowerInvariant()
$authMigration = Join-Path $projectRoot 'sql/migrations/V0004__init_auth.sql'
$authChecksum = (Get-FileHash -LiteralPath $authMigration -Algorithm SHA256).Hash.ToLowerInvariant()
$entryPoint = Join-Path $PSScriptRoot "$Mode.sql"

$lateMigrations = @(
    'V0005__init_rbac.sql',
    'V0006__init_rls.sql',
    'V0007__init_grants.sql',
    'V0008__init_audit.sql',
    'V0009__reserve_extension_schemas.sql',
    'V0010__web_identities.sql',
    'V0011__web_admin_sessions.sql',
    'V0012__tenant_invitations.sql',
    'V0013__tenant_member_management.sql',
    'V0014__tenant_workspace_settings.sql',
    'V0015__iot.sql'
)
$lateArguments = for ($index = 0; $index -lt $lateMigrations.Count; $index++) {
    $filename = $lateMigrations[$index]
    $checksum = (Get-FileHash -LiteralPath (Join-Path $projectRoot "sql/migrations/$filename") -Algorithm SHA256).Hash.ToLowerInvariant()
    '-v'
    'v{0:D4}_checksum={1}' -f ($index + 5), $checksum
}

& $PsqlPath -X -w -d $Connection -v "v0001_checksum=$firstChecksum" -v "v0002_checksum=$secondChecksum" -v "v0003_checksum=$platformChecksum" -v "v0004_checksum=$authChecksum" @lateArguments -f $entryPoint
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
