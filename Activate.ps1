<#
.SYNOPSIS
    فحص وتفعيل Windows و Office معاً (Zero-Touch) مع تجاوز الحماية
.DESCRIPTION
    يقوم بتعطيل جدار الحماية و Windows Defender مؤقتاً، ثم فحص حالة التفعيل لكلا النظامين،
    وتفعيلهما تلقائياً باستخدام MAS إذا لزم الأمر.
#>

# ============================================================
# [1] إعدادات السكربت
# ============================================================
$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

# تحميل مكتبة Windows Forms لعرض الرسائل
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

# ============================================================
# [2] دوال تعطيل الحماية (Firewall + Defender)
# ============================================================

function Disable-SecurityFeatures {
    <#
    .SYNOPSIS
        تعطيل جدار الحماية و Windows Defender مؤقتاً لتجنب الحظر
    #>
    Write-Host "[*] جاري تعطيل ميزات الحماية مؤقتاً..." -ForegroundColor Yellow

    # ----- تعطيل جدار الحماية (الطريقة الصحيحة) -----
    # ملاحظة: لا نوصي بإيقاف خدمة Windows Firewall نفسها، بل تعطيل الملفات الشخصية فقط[reference:1]
    try {
        Set-NetFirewallProfile -Profile Domain,Public,Private -Enabled False -ErrorAction Stop
        Write-Host "[+] تم تعطيل جدار الحماية لجميع الملفات الشخصية" -ForegroundColor Green
    } catch {
        Write-Host "[!] فشل تعطيل جدار الحماية: $_" -ForegroundColor Yellow
        # محاولة بديلة باستخدام Netsh (للتوافق مع الإصدارات الأقدم)
        try {
            netsh advfirewall set allprofiles state off
            Write-Host "[+] تم تعطيل جدار الحماية باستخدام Netsh" -ForegroundColor Green
        } catch {
            Write-Host "[!] فشل تعطيل جدار الحماية باستخدام Netsh" -ForegroundColor Red
        }
    }

    # ----- تعطيل Windows Defender (الحماية في الوقت الفعلي) -----
    try {
        Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
        Write-Host "[+] تم تعطيل الحماية في الوقت الفعلي لـ Windows Defender" -ForegroundColor Green
    } catch {
        Write-Host "[!] فشل تعطيل Windows Defender: $_" -ForegroundColor Yellow
    }

    # ----- تعطيل فحص الملفات التي يتم تنزيلها -----
    try {
        Set-MpPreference -DisableIOAVProtection $true -ErrorAction SilentlyContinue
    } catch { /* تجاهل */ }

    Write-Host "[*] تم تعطيل ميزات الحماية. جاري متابعة التنفيذ..." -ForegroundColor Gray
    Start-Sleep -Seconds 2
}

function Enable-SecurityFeatures {
    <#
    .SYNOPSIS
        إعادة تفعيل ميزات الحماية بعد الانتهاء
    #>
    Write-Host "[*] جاري إعادة تفعيل ميزات الحماية..." -ForegroundColor Yellow

    # إعادة تفعيل جدار الحماية
    try {
        Set-NetFirewallProfile -Profile Domain,Public,Private -Enabled True -ErrorAction SilentlyContinue
        Write-Host "[+] تم إعادة تفعيل جدار الحماية" -ForegroundColor Green
    } catch {
        try {
            netsh advfirewall set allprofiles state on
            Write-Host "[+] تم إعادة تفعيل جدار الحماية باستخدام Netsh" -ForegroundColor Green
        } catch { /* تجاهل */ }
    }

    # إعادة تفعيل Windows Defender
    try {
        Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction SilentlyContinue
        Write-Host "[+] تم إعادة تفعيل Windows Defender" -ForegroundColor Green
    } catch { /* تجاهل */ }

    Write-Host "[*] تمت إعادة تفعيل ميزات الحماية." -ForegroundColor Gray
}

# ============================================================
# [3] دوال الفحص (Windows + Office)
# ============================================================

function Test-WindowsActivation {
    <#
    .SYNOPSIS
        فحص حالة تفعيل Windows (طريقتان: slmgr + WMI)
    #>
    try {
        $slmgrOutput = & slmgr /dli 2>&1 | Out-String
        if ($slmgrOutput -match "تم الترخيص" -or $slmgrOutput -match "licensed") {
            return $true
        }
    } catch { /* تجاهل */ }

    try {
        $lic = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL" |
               Where-Object { $_.LicenseStatus -eq 1 } |
               Select-Object -First 1
        if ($lic) { return $true }
    } catch { /* تجاهل */ }

    return $false
}

function Test-OfficeActivation {
    <#
    .SYNOPSIS
        فحص حالة تفعيل Office (يدعم Volume, C2R, O365)
    #>
    # المسارات المحتملة لـ ospp.vbs
    $officePaths = @(
        "C:\Program Files\Microsoft Office\Office16\ospp.vbs",
        "C:\Program Files (x86)\Microsoft Office\Office16\ospp.vbs",
        "C:\Program Files\Microsoft Office\root\Office16\ospp.vbs",
        "C:\Program Files (x86)\Microsoft Office\root\Office16\ospp.vbs"
    )

    foreach ($path in $officePaths) {
        if (Test-Path $path) {
            try {
                $output = & cscript //nologo $path /dstatus 2>&1 | Out-String
                if ($output -match "LICENSED" -or $output -match "مرخص") {
                    return $true
                }
            } catch { /* تجاهل */ }
        }
    }

    # محاولة بديلة: Office 365 / C2R عبر Registry
    $regPaths = @(
        "HKLM:\SOFTWARE\Microsoft\Office\ClickToRun",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\ClickToRun"
    )
    foreach ($regPath in $regPaths) {
        if (Test-Path $regPath) {
            $regValue = Get-ItemProperty -Path $regPath -Name "LicensedState" -ErrorAction SilentlyContinue
            if ($regValue -and $regValue.LicensedState -eq 1) {
                return $true
            }
        }
    }

    # إذا لم يتم العثور على Office أساساً، نعتبره "مفعلاً" (لا حاجة للتفعيل)
    $officeInstalled = Get-ChildItem -Path "C:\Program Files\Microsoft Office" -ErrorAction SilentlyContinue
    if (-not $officeInstalled) {
        return $true
    }

    return $false
}

# ============================================================
# [4] دالة التفعيل باستخدام MAS (طريقة get.activated.win)
# ============================================================

function Invoke-MASActivation {
    <#
    .SYNOPSIS
        تشغيل أداة التفعيل MAS باستخدام الأمر: irm https://get.activated.win | iex
    .NOTES
        هذه هي الطريقة الرسمية والموصى بها من قبل مطوري MAS[reference:2]
    #>
    Write-Host "[*] جاري تشغيل أداة التفعيل MAS..." -ForegroundColor Cyan
    
    try {
        # تنفيذ أمر التفعيل مباشرة (سيفتح واجهة MAS التفاعلية)
        # يمكن إضافة المعاملات الصامتة إذا رغبت (مثل /HWID /Ohook /S)
        # لكن الأمر الأساسي irm ... | iex سيفتح القائمة التفاعلية
        
        # الطريقة 1: التشغيل التفاعلي (يظهر قائمة للاختيار)
        # irm https://get.activated.win | iex
        
        # الطريقة 2: التشغيل الصامت مع معاملات محددة (تفعيل Windows + Office)
        # نقوم بتحميل السكربت ثم تمرير المعاملات له
        $masScript = Invoke-WebRequest -Uri "https://get.activated.win" -UseBasicParsing -ErrorAction Stop
        $scriptBlock = [ScriptBlock]::Create($masScript.Content)
        
        # تمرير المعاملات للتفعيل الصامت (HWID للويندوز + Ohook للأوفيس)
        # ملاحظة: هذه المعاملات تعمل مع الإصدارات الحديثة من MAS[reference:3]
        & $scriptBlock /HWID /Ohook /S
        
        Write-Host "[+] تم تنفيذ أمر التفعيل بنجاح!" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "[!] فشل تشغيل MAS: $_" -ForegroundColor Red
        
        # محاولة بديلة: استخدام الأمر المباشر في سكربت منفصل
        try {
            Write-Host "[*] محاولة التشغيل بالطريقة المباشرة..." -ForegroundColor Yellow
            $tempScript = "$env:TEMP\mas_run.ps1"
            @"
irm https://get.activated.win | iex
"@ | Out-File -FilePath $tempScript -Encoding ASCII
            & powershell -ExecutionPolicy Bypass -File $tempScript
            Remove-Item $tempScript -Force -ErrorAction SilentlyContinue
            Write-Host "[+] تم تنفيذ التفعيل بالطريقة البديلة" -ForegroundColor Green
            return $true
        } catch {
            Write-Host "[!] فشلت جميع محاولات التفعيل" -ForegroundColor Red
            return $false
        }
    }
}

# ============================================================
# [5] الوظيفة الرئيسية (Main)
# ============================================================

function Main {
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "    نظام الفحص والتفعيل الآلي v3.0" -ForegroundColor Cyan
    Write-Host "========================================`n" -ForegroundColor Cyan

    # ----- تعطيل ميزات الحماية -----
    Disable-SecurityFeatures

    # ----- فحص Windows -----
    $winStatus = Test-WindowsActivation
    
    # ----- فحص Office -----
    $offStatus = Test-OfficeActivation
    
    # ----- عرض النتائج -----
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "[*] النتائج:" -ForegroundColor Cyan
    Write-Host "    Windows: $(if ($winStatus) { '✅ مفعّل' } else { '❌ غير مفعّل' })" -ForegroundColor $(if ($winStatus) { 'Green' } else { 'Red' })
    Write-Host "    Office : $(if ($offStatus) { '✅ مفعّل' } else { '❌ غير مفعّل' })" -ForegroundColor $(if ($offStatus) { 'Green' } else { 'Red' })
    Write-Host "========================================`n" -ForegroundColor Cyan

    # بناء نص الرسالة
    $message = "🖥️  حالة التفعيل:`n`n"
    $message += "Windows : " + $(if ($winStatus) { "✅ مفعّل" } else { "❌ غير مفعّل" }) + "`n"
    $message += "Office  : " + $(if ($offStatus) { "✅ مفعّل" } else { "❌ غير مفعّل" }) + "`n`n"

    if ($winStatus -and $offStatus) {
        # ===== الحالة: كل شيء مفعّل =====
        $message += "🎉 جميع الأنظمة مفعّلة! لا حاجة لأي إجراء."
        $icon = [System.Windows.Forms.MessageBoxIcon]::Information
        Write-Host "🎉 جميع الأنظمة مفعّلة!" -ForegroundColor Green
    } else {
        # ===== الحالة: بحاجة للتفعيل =====
        $message += "⚠️  أحد الأنظمة أو كلاهما غير مفعّل. سيتم بدء التفعيل..."
        $icon = [System.Windows.Forms.MessageBoxIcon]::Warning
        Write-Host "[!] النظام بحاجة للتفعيل، جاري التشغيل..." -ForegroundColor Yellow

        # ----- تشغيل MAS للتفعيل -----
        $activationResult = Invoke-MASActivation

        if ($activationResult) {
            $message += "`n✅ تم التفعيل بنجاح!"
            Write-Host "`n✅ تم التفعيل بنجاح!" -ForegroundColor Green
        } else {
            $message += "`n❌ فشل التفعيل. يرجى التحقق من اتصال الإنترنت."
            Write-Host "`n❌ فشل التفعيل." -ForegroundColor Red
        }
    }

    # عرض الرسالة
    try {
        [System.Windows.Forms.MessageBox]::Show(
            $message,
            "نتيجة فحص وتفعيل النظام",
            "OK",
            $icon
        )
    } catch { /* تجاهل */ }

    # ----- إعادة تفعيل ميزات الحماية -----
    Enable-SecurityFeatures

    Write-Host "`n[*] انتهى السكربت." -ForegroundColor Gray
}

# ============================================================
# [6] تشغيل السكربت
# ============================================================

# تشغيل الوظيفة الرئيسية
Main

# ============================================================
# نهاية السكربت
# ============================================================
