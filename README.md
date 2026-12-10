# Windows Runtime Installer

Установщик библиотек для игр и программ на Windows 11 и Windows 10 22H2 x64. Распакуйте ZIP целиком и запустите `Install.exe`. После подтверждения UAC появится окно с ходом установки и результатом. Установщик скачает пакеты с сайтов производителей, проверит SHA-256 и подписи Authenticode и запустит компоненты в тихом режиме. Для загрузки нужен интернет.

[Скачать ZIP последнего релиза](https://github.com/moz9/Windows-Runtime-Installer/releases/latest/download/Windows-Runtime-Installer.zip) · [Релиз и контрольная сумма SHA-256](https://github.com/moz9/Windows-Runtime-Installer/releases/latest)

## Исходный код и запуск из PowerShell

В ZIP из ветки `main` лежит исходный код. Для сборки `Install.exe` запустите `Build-Release.ps1` в 64-битной Windows. Из исходников можно также запустить `Install.ps1` в PowerShell. [Скачать исходный код](https://codeload.github.com/moz9/Windows-Runtime-Installer/zip/refs/heads/main).

## Состав

| Компонент | Версии и архитектуры |
| --- | --- |
| Microsoft Visual C++ Redistributable | 2005, 2008, 2010, 2012, 2013 и актуальный v14, все x86 и x64 |
| .NET Framework | 4.8.1 и 3.5. До Windows 11 26H1 включается компонент `NetFx3`, начиная с 26H1 используется отдельный установщик Microsoft |
| .NET Desktop Runtime | 10 LTS и 8 для совместимости со старыми программами, обе версии x86 и x64 |
| .NET SDK | 10 LTS x64 |
| Игровые библиотеки | DirectX End-User Runtimes June 2010, Microsoft XNA 4.0 Refresh, Creative OpenAL |

Устанавливаются и x86-пакеты, поскольку многие игры и программы остаются 32-битными. .NET 8 и старые Visual C++ включены для приложений, которые зависят от этих версий. Они завершили жизненный цикл поддержки Microsoft. [Политика поддержки .NET](https://dotnet.microsoft.com/en-us/platform/support/policy). [Версии Visual C++](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist/).

Скрипт показывает результаты по каждому компоненту и сообщает, когда Windows нужно перезапустить. Журналы находятся в `%LOCALAPPDATA%\WindowsRuntimeInstaller\Logs` учётной записи, под которой подтверждён UAC. Код завершения `0` означает успех, `3010` означает, что требуется ручная перезагрузка, `1` означает, что хотя бы один пакет завершился с ошибкой. Для .NET Framework 3.5 на сборках ниже 28000 может потребоваться доступ к Windows Update.

## Команды PowerShell 5.1

```powershell
# Показать план без установки и скачивания
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Plan

# Установить набор без SDK для разработки
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -RuntimeOnly

# Скачать и проверить весь каталог без установки
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -VerifyDownloads
```

## Обновление каталога и сборка

GitHub Actions проверяет Visual C++ v14 и .NET 10 каждый вторник. Результат появляется в сводке задания **Check upstream runtime updates**. Исходные адреса и контрольные суммы установщиков хранятся в `packages.json`.

```powershell
# Проверить доступность обновлений
.\Update-Packages.ps1

# Обновить локальный каталог по данным Microsoft
.\Update-Packages.ps1 -Write

# Проверить планы установки и сборку архива
.\Test-Installer.ps1

# Собрать ZIP и файл .sha256 в dist
.\Build-Release.ps1
```

Для обновлений .NET скрипт сверяет SHA-512 из метаданных Microsoft и подпись файла. Для Visual C++ v14 он сверяет подпись, архитектуру и версию. Новые версии и хеши попадают в архив после обновления `packages.json` и пересборки. Перед выпуском выполните `-VerifyDownloads` и проверьте установку первого запуска и повторный запуск в чистой Windows x64.

## Авторство

Самостоятельное продолжение идеи [All-in-One-Runtime-Installer от BloopSmasher](https://github.com/BloopSmasher/All-in-One-Runtime-Installer). Код обвязки распространяется по [лицензии MIT](LICENSE). Условия использования скачиваемых компонентов определяют Microsoft и Creative.
