<#
.SYNOPSIS
    سكربت الفحص والتفعيل الآلي لنظامي Windows و Office
.DESCRIPTION
    يقوم السكربت بـ:
    1. فحص حالة تفعيل Windows بدقة (باستخدام slmgr و SoftwareLicensingProduct)
    2. فحص حالة تفعيل Office بكافة إصداراته (C2R, O365, Volume)
    3. إذا كان كلاهما مفعلاً → عرض رسالة خضراء وخروج
    4. إذا كان أحدهما أو كلاهما غير مفعل → تشغيل MAS بصيغة صامتة
.NOTES
    يعمل السكربت مع: Windows 10/11, Office 2016/2019/2021/365 (C2R و Volume)
#>

# ============================================================
# [1] إعدادات السكربت
# ============================================================

$ErrorActionPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"

# ============================================================
# [2] دوال الفحص المساعدة
# ============================================================

function Test-WindowsActivation {
    <#
    .SYNOPSIS
        فحص حالة تفعيل Windows باستخدام طريقتين متكاملتين
    #>
    
    Write-Host "[*] جاري فحص حالة تفعيل Windows..." -ForegroundColor Cyan
    
    # الطريقة الأولى: استخدام slmgr /dli (الأكثر دقة)
    try {
        $slmgrOutput = & slmgr /dli 2>&1 | Out-String
        if ($slmgrOutput -match "تم الترخيص" -or $slmgrOutput -match "licensed") {
            Write-Host "[+] Windows: مفعّل (slmgr)" -ForegroundColor Green
            return $true
        }
        if ($slmgrOutput -match "Not licensed" -or $slmgrOutput -match "غير مرخص") {
            Write-Host "[-] Windows: غير مفعّل (slmgr)" -ForegroundColor Red
            return $false
        }
    } catch {
        Write-Host "[!] فشل slmgr، جاري استخدام الطريقة البديلة..." -ForegroundColor Yellow
    }
    
    # الطريقة الثانية: استخدام WMI/CIM (احتياطي)
    try {
        $lic = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL" | 
              Where-Object { $_.LicenseStatus -eq 1 } | 
              Select-Object -First 1
        if ($lic) {
            Write-Host "[+] Windows: مفعّل (WMI)" -ForegroundColor Green
            return $true
        } else {
            Write-Host "[-] Windows: غير مفعّل (WMI)" -ForegroundColor Red
            return $false
        }
    } catch {
        Write-Host "[!] فشل كلا الأسلوبين" -ForegroundColor Red
        return $false
    }
}

function Test-OfficeActivation {
    <#
    .SYNOPSIS
        فحص حالة تفعيل Office بكافة إصداراته
        يدعم: Office 2016/2019/2021 (C2R و Volume) و Office 365
    #>
    
    Write-Host "[*] جاري فحص حالة تفعيل Office..." -ForegroundColor Cyan
    
    # ===== المسارات المحتملة لـ ospp.vbs =====
    $officePaths = @(
        "C:\Program Files\Microsoft Office\Office16\ospp.vbs",
        "C:\Program Files (x86)\Microsoft Office\Office16\ospp.vbs",
        "C:\Program Files\Microsoft Office\root\Office16\ospp.vbs",
        "C:\Program Files (x86)\Microsoft Office\root\Office16\ospp.vbs"
    )
    
    # ===== البحث عن ospp.vbs =====
    $osppPath = $null
    foreach ($path in $officePaths) {
        if (Test-Path $path) {
            $osppPath = $path
            break
        }
    }
    
    # ===== إذا كان Office مثبتاً =====
    if ($osppPath) {
        Write-Host "[*] تم العثور على ospp.vbs في: $osppPath" -ForegroundColor Gray
        
        try {
            $output = & cscript //nologo $osppPath /dstatus 2>&1 | Out-String
            
            # التحقق من وجود "LICENSED" في المخرجات
            if ($output -match "LICENSED" -or $output -match "مرخص") {
                Write-Host "[+] Office: مفعّل (Volume Licensing)" -ForegroundColor Green
                return $true
            }
            
            if ($output -match "---" -and $output -notmatch "LICENSED") {
                Write-Host "[-] Office: غير مفعّل (Volume Licensing)" -ForegroundColor Red
                return $false
            }
        } catch {
            Write-Host "[!] فشل تشغيل ospp.vbs" -ForegroundColor Yellow
        }
    }
    
    # ===== محاولة بديلة: Office 365 / C2R =====
    try {
        # التحقق من وجود Office 365 عبر Registry
        $regPaths = @(
            "HKLM:\SOFTWARE\Microsoft\Office\ClickToRun",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\ClickToRun"
        )
        
        foreach ($regPath in $regPaths) {
            if (Test-Path $regPath) {
                Write-Host "[*] تم اكتشاف Office Click-to-Run (O365)" -ForegroundColor Gray
                
                # استخدام vnextdiag.ps1 إن وجد
                $vnextDiag = Get-ChildItem -Path "C:\Program Files\Microsoft Office\root\*" -Filter "vnextdiag.ps1" -Recurse -ErrorAction SilentlyContinue | 
                             Select-Object -First 1
                
                if ($vnextDiag) {
                    $output = & powershell -ExecutionPolicy Bypass -File $vnextDiag.FullName 2>&1 | Out-String
                    if ($output -match "Licensed" -or $output -match "مرخص") {
                        Write-Host "[+] Office 365: مفعّل" -ForegroundColor Green
                        return $true
                    }
                }
                
                # فحص Registry مباشرةً (حالة التفعيل)
                $regValue = Get-ItemProperty -Path $regPath -Name "LicensedState" -ErrorAction SilentlyContinue
                if ($regValue -and $regValue.LicensedState -eq 1) {
                    Write-Host "[+] Office 365: مفعّل (Registry)" -ForegroundColor Green
                    return $true
                }
            }
        }
    } catch {
        Write-Host "[!] فشل فحص Office 365" -ForegroundColor Yellow
    }
    
    # ===== التحقق النهائي: هل Office مثبت أصلاً؟ =====
    $officeInstalled = Get-ChildItem -Path "C:\Program Files\Microsoft Office" -ErrorAction SilentlyContinue
    if (-not $officeInstalled) {
        Write-Host "[!] Office غير مثبت على هذا النظام" -ForegroundColor Yellow
        return $true  # نعتبره "مفعّل" لأننا لا نحتاج لتفعيله
    }
    
    Write-Host "[-] Office: غير مفعّل (تعذر تحديد الحالة)" -ForegroundColor Red
    return $false
}

# ============================================================
# [3] دوال التفعيل (باستخدام MAS الصامت)
# ============================================================

function Invoke-SilentActivation {
    <#
    .SYNOPSIS
        تشغيل MAS بصيغة صامتة تماماً بدون أي تفاعل بشري
    .NOTES
        تستخدم الأوامر الصامتة الموصى بها من توثيق MAS الرسمي[reference:1][reference:2]
    #>
    
    Write-Host "[*] بدء عملية التفعيل الصامت..." -ForegroundColor Cyan
    
    # ===== تحميل MAS =====
    $masUrl = "https://raw.githubusercontent.com/massgravel/Microsoft-Activation-Scripts/master/MAS/All-In-One-Version/MAS_AIO.cmd"
    $masPath = "$env:TEMP\MAS_AIO.cmd"
    
    Write-Host "[*] جاري تحميل MAS من: $masUrl" -ForegroundColor Gray
    
    try {
        # تحميل مع إعادة المحاولة (تجاوز مشاكل الإنترنت)
        $retries = 3
        $downloaded = $false
        while ($retries -gt 0 -and -not $downloaded) {
            try {
                Invoke-WebRequest -Uri $masUrl -OutFile $masPath -UseBasicParsing -ErrorAction Stop
                $downloaded = $true
                Write-Host "[+] تم تحميل MAS بنجاح" -ForegroundColor Green
            } catch {
                $retries--
                Write-Host "[!] فشل التحميل، المحاولات المتبقية: $retries" -ForegroundColor Yellow
                if ($retries -gt 0) { Start-Sleep -Seconds 3 }
            }
        }
        
        if (-not $downloaded) {
            Write-Host "[!] فشل تحميل MAS، جاري استخدام النسخة المحلية إن وجدت..." -ForegroundColor Yellow
            # محاولة استخدام MAS من مجلد محلي
            $localMas = Get-ChildItem -Path "C:\MAS" -Filter "MAS_AIO.cmd" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($localMas) {
                $masPath = $localMas.FullName
                Write-Host "[+] تم العثور على MAS محلي في: $masPath" -ForegroundColor Green
            } else {
                Write-Host "[!] لا يوجد MAS محلي، سأحاول التحميل مرة أخرى..." -ForegroundColor Red
                # محاولة أخيرة من مصدر بديل
                $masUrl = "https://gitlab.com/massgrave/Microsoft-Activation-Scripts/-/raw/master/MAS/All-In-One-Version/MAS_AIO.cmd"
                Invoke-WebRequest -Uri $masUrl -OutFile $masPath -UseBasicParsing -ErrorAction Stop
            }
        }
    } catch {
        Write-Host "[!] فشل تحميل MAS: $_" -ForegroundColor Red
        return $false
    }
    
    # ===== تشغيل MAS بصيغة صامتة =====
    Write-Host "[*] تشغيل MAS مع خيارات التفعيل الصامتة..." -ForegroundColor Cyan
    
    # تفعيل Windows باستخدام HWID (ترخيص رقمي دائم)[reference:3]
    # تفعيل Office باستخدام Ohook (تفعيل دائم)[reference:4]
    # استخدام /S للتشغيل الصامت (بدون مخرجات)[reference:5]
    
    $activationCmd = "`"$masPath`" /HWID /Ohook /S"
    
    Write-Host "[*] تنفيذ: $activationCmd" -ForegroundColor Gray
    
    try {
        $process = Start-Process -FilePath "cmd.exe" -ArgumentList "/c $activationCmd" -Wait -NoNewWindow -PassThru
        
        if ($process.ExitCode -eq 0) {
            Write-Host "[+] تم التفعيل بنجاح!" -ForegroundColor Green
            return $true
        } else {
            Write-Host "[!] فشل التفعيل (رمز الخطأ: $($process.ExitCode))" -ForegroundColor Red
            
            # محاولة بديلة: استخدام TSforge (يدعم جميع الإصدارات)[reference:6]
            Write-Host "[*] محاولة استخدام TSforge..." -ForegroundColor Yellow
            $tsforgeCmd = "`"$masPath`" /Z-WindowsESUOffice /S"
            $process2 = Start-Process -FilePath "cmd.exe" -ArgumentList "/c $tsforgeCmd" -Wait -NoNewWindow -PassThru
            
            if ($process2.ExitCode -eq 0) {
                Write-Host "[+] تم التفعيل باستخدام TSforge!" -ForegroundColor Green
                return $true
            } else {
                Write-Host "[!] فشلت جميع محاولات التفعيل" -ForegroundColor Red
                return $false
            }
        }
    } catch {
        Write-Host "[!] خطأ أثناء تشغيل MAS: $_" -ForegroundColor Red
        return $false
    } finally {
        # ===== تنظيف الآثار =====
        if (Test-Path $masPath) {
            Remove-Item $masPath -Force -ErrorAction SilentlyContinue
            Write-Host "[*] تم تنظيف الملفات المؤقتة" -ForegroundColor Gray
        }
    }
}

# ============================================================
# [4] الوظيفة الرئيسية (Main)
# ============================================================

function Main {
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "    نظام الفحص والتفعيل الآلي v2.0" -ForegroundColor Cyan
    Write-Host "========================================`n" -ForegroundColor Cyan
    
    # ===== فحص Windows =====
    $winStatus = Test-WindowsActivation
    
    # ===== فحص Office =====
    $offStatus = Test-OfficeActivation
    
    # ===== اتخاذ القرار =====
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "[*] النتائج:" -ForegroundColor Cyan
    Write-Host "    Windows: $(if ($winStatus) { '✅ مفعّل' } else { '❌ غير مفعّل' })" -ForegroundColor $(if ($winStatus) { 'Green' } else { 'Red' })
    Write-Host "    Office : $(if ($offStatus) { '✅ مفعّل' } else { '❌ غير مفعّل' })" -ForegroundColor $(if ($offStatus) { 'Green' } else { 'Red' })
    Write-Host "========================================`n" -ForegroundColor Cyan
    
    if ($winStatus -and $offStatus) {
        # ===== الحالة: كل شيء مفعّل =====
        Write-Host "🎉 جميع الأنظمة مفعّلة! لا حاجة لأي إجراء." -ForegroundColor Green
        Write-Host "   Windows: مفعّل" -ForegroundColor Green
        Write-Host "   Office : مفعّل" -ForegroundColor Green
        
        # عرض واجهة GUI صغيرة (اختياري)
        try {
            [System.Windows.Forms.MessageBox]::Show(
                "✅ جميع الأنظمة مفعّلة بنجاح!`n`nWindows: مفعّل`nOffice: مفعّل",
                "نتيجة التفعيل",
                "OK",
                "Information"
            )
        } catch {
            # إذا لم يكن Forms متاحاً، نكتفي بالكونسول
        }
    } else {
        # ===== الحالة: بحاجة للتفعيل =====
        Write-Host "[!] النظام بحاجة للتفعيل، جاري التشغيل الصامت..." -ForegroundColor Yellow
        
        $activationResult = Invoke-SilentActivation
        
        if ($activationResult) {
            Write-Host "`n✅ تم التفعيل بنجاح!" -ForegroundColor Green
            
            # عرض رسالة نجاح
            try {
                [System.Windows.Forms.MessageBox]::Show(
                    "✅ تم التفعيل بنجاح!`n`nWindows: مفعّل`nOffice: مفعّل",
                    "نتيجة التفعيل",
                    "OK",
                    "Information"
                )
            } catch {
                # تجاهل
            }
        } else {
            Write-Host "`n❌ فشل التفعيل. يرجى التحقق من اتصال الإنترنت والمحاولة يدوياً." -ForegroundColor Red
            
            try {
                [System.Windows.Forms.MessageBox]::Show(
                    "❌ فشل التفعيل!`n`nيرجى التحقق من اتصال الإنترنت والمحاولة يدوياً.",
                    "خطأ في التفعيل",
                    "OK",
                    "Error"
                )
            } catch {
                # تجاهل
            }
        }
    }
    
    # ===== تنظيف النهائي =====
    Write-Host "`n[*] انتهى السكربت." -ForegroundColor Gray
}

# ============================================================
# [5] تشغيل السكربت
# ============================================================

# تحميل Assembly الخاص بـ Windows Forms (لـ GUI)
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
} catch {
    # تجاهل إذا لم يكن متاحاً
}

# تشغيل الوظيفة الرئيسية
Main

# ============================================================
# نهاية السكربت
# ============================================================