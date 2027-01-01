# Self-test catalog: writes ONLY to HKCU\Software\RemoraSelfTest and a temp file. Safe to run unelevated.
@{
    Tweaks = @(
        @{
            Id = 'test.dword'; Name = 'Self-test DWord + string'; Risk = 'low'; Phase = 10
            Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Flag'; Kind = 'DWord'; Value = 1 }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'BigDword'; Kind = 'DWord'; Value = 4294967295 }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Text'; Kind = 'String'; Value = 'hello' }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Multi'; Kind = 'MultiString'; Value = @('a', 'b') }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Bin'; Kind = 'Binary'; Value = '00-01-ff' }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest\Made'; Op = 'EnsureKey' }
            )
        }
        @{
            Id = 'test.dependent'; Name = 'Self-test N/A until test.dword made its key'; Risk = 'low'; Phase = 20
            Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest\Made'; Name = 'Child'; Kind = 'DWord'; Value = 3; RequireKey = $true }
            )
        }
        @{
            Id = 'test.delete'; Name = 'Self-test delete value'; Risk = 'low'; Phase = 20
            Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'ToDelete'; Op = 'DeleteValue' }
            )
        }
        @{
            Id = 'test.exec'; Name = 'Self-test exec'; Risk = 'low'; Phase = 30; Sweep = $true
            Actions = @(
                @{ Type = 'Exec'; Test = 'Test-Path "$env:TEMP\remora-selftest.flag"'; Apply = 'Set-Content "$env:TEMP\remora-selftest.flag" 1'; Revert = 'Remove-Item "$env:TEMP\remora-selftest.flag" -Force' }
            )
        }
        @{
            Id = 'test.leftover'; Name = 'Self-test: the second action makes the first one necessary'; Risk = 'low'; Phase = 30
            Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Leftover'; Op = 'DeleteValue' }
                @{ Type = 'Exec'; Test = 'Test-Path HKCU:\Software\RemoraSelfTest\Ran'; Apply = 'New-Item HKCU:\Software\RemoraSelfTest\Ran -Force; Set-ItemProperty HKCU:\Software\RemoraSelfTest Leftover 1'; Revert = 'Remove-Item HKCU:\Software\RemoraSelfTest\Ran' }
            )
        }
        @{
            Id = 'test.optional'; Name = 'Self-test optional value in a key that apply makes'; Risk = 'low'; Phase = 30
            Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest\New'; Name = 'Kept'; Kind = 'DWord'; Value = 1 }
                @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest\New'; Name = 'Blocked'; Kind = 'DWord'; Value = 1; Optional = $true }
            )
        }
        @{
            Id = 'test.service-na'; Name = 'Self-test missing service is N/A'; Risk = 'low'
            Actions = @( @{ Type = 'Service'; Name = 'NoSuchServiceXyz'; Start = 'Disabled' } )
        }
        @{
            Id = 'test.badbuild'; Name = 'Self-test build gate'; Risk = 'low'; Builds = @{ Min = 99999 }
            Actions = @( @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Never'; Kind = 'DWord'; Value = 1 } )
        }
    )
}
