<#
.SYNOPSIS
  教务处 Web 管理后台 · 浏览器端端到端测试（Playwright CLI 驱动）

.DESCRIPTION
  用 playwright-cli 打开**真实浏览器（headed + persistent）**访问后台，并执行
  tools\admin-web-ui-e2e.js 中的用例脚本，覆盖「账号开通（注册）→ 登录 → 业务主体
  流程 → 退出」全链路共 15 组、66 条用例：

    S0  环境与部署探活            S8  报表导出中心
    S1  账号开通与登录             S9  规则配置
    S2  学时统计看板               S10 操作日志与哈希链
    S3  课时明细                   S11 账号安全（修改密码往返）
    S4  课程清单                   S12 退出登录
    S5  补签审核                   S13 角色与权限（院系管理员）
    S6  申诉处理                   S14 安全边界（伪造令牌 / 非后台角色 / 失败限流）
    S7  数据导入中心

.PARAMETER Base
  被测服务地址，默认 http://127.0.0.1:8081

.PARAMETER Script
  用例脚本（Playwright 代码，由 playwright-cli run-code 执行），默认 tools\admin-web-ui-e2e.js

.PARAMETER Report
  报告落盘路径，默认 tools\admin-web-ui-e2e.result.txt

.EXAMPLE
  cd backend
  node server.js                                              # 另一个窗口
  powershell -ExecutionPolicy Bypass -File tools\admin-web-ui-e2e.ps1

.NOTES
  前置依赖：后端已启动、playwright-cli 已安装（npm i -g @playwright/cli）。
  重要：本脚本必须作为**一个整体、由同一条命令**运行——playwright-cli 的浏览器会话
  随启动它的宿主进程结束而回收，拆成多条命令分步执行会报
  `Browser 'default' is not open`。
#>
[CmdletBinding()]
param(
  [string]$Base = 'http://127.0.0.1:8081',
  [string]$Script = 'tools\admin-web-ui-e2e.js',
  [string]$Report = 'tools\admin-web-ui-e2e.result.txt'
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

if (-not (Test-Path -LiteralPath $Script)) {
  Write-Host ('用例脚本不存在：' + $Script)
  exit 2
}

Write-Host ('打开浏览器（headed + persistent）：' + $Base + '/admin/')
& playwright-cli kill-all 2>&1 | Out-Null
& playwright-cli open --headed --persistent ($Base + '/admin/') 2>&1 | Out-Null
Start-Sleep -Seconds 3

Write-Host '执行用例脚本（约 3–6 分钟，请勿中断）...'
$out = & playwright-cli run-code --filename=$Script 2>&1 | Out-String
$m = [regex]::Match($out, '(?s)### Result\s*("(?:[^"\\]|\\.)*")')
if (-not $m.Success) {
  Write-Host '未能解析用例报告，原始输出如下：'
  Write-Host $out
  & playwright-cli close 2>&1 | Out-Null
  exit 3
}

$reportText = $m.Groups[1].Value | ConvertFrom-Json
Write-Host $reportText
$reportText | Set-Content -LiteralPath $Report -Encoding UTF8
Write-Host ''
Write-Host ('报告已保存：' + $Report)

& playwright-cli close 2>&1 | Out-Null

$summary = ($reportText -split "`n") | Where-Object { $_ -match 'E2E_SUMMARY' }
if ($summary -match 'fail=(\d+)') {
  if ([int]$Matches[1] -gt 0) { exit 1 }
}
exit 0
