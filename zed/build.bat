@echo off
rem Double-click to build the bitstream. Finds Vivado 2025.2 in its usual places. No board needed.
cd /d "%~dp0"
set "V="
for %%D in (C D E F) do for %%P in (Xilinx AMDDesignTools) do if exist "%%D:\%%P\2025.2\Vivado\bin\vivado.bat" set "V=%%D:\%%P\2025.2\Vivado\bin\vivado.bat"
if not defined V echo Vivado 2025.2 was not found.& pause& exit /b 1
rem A very long PYTHONPATH from other tools can trouble Vivado's own start scripts.
set "PYTHONPATH="
powershell -NoProfile -Command "Get-CimInstance Win32_OperatingSystem | Format-List LastBootUpTime,TotalVisibleMemorySize,FreePhysicalMemory,FreeVirtualMemory" > mem.txt
type mem.txt
echo Building. Leave this window open until it says BUILD OK or FAILED.
call "%V%" -mode batch -notrace -source build.tcl -log build.log -journal build.jou
echo.
findstr /B /C:"LEMMA" build.log
pause
