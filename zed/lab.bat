@echo off
rem Lab session. Connect and switch on the ZedBoard first, then double-click. When it says Connected, type: demo
cd /d "%~dp0"
set "V="
for %%D in (C D E F) do for %%P in (Xilinx AMDDesignTools) do if exist "%%D:\%%P\2025.2\Vivado\bin\vivado.bat" set "V=%%D:\%%P\2025.2\Vivado\bin\vivado.bat"
if not defined V echo Vivado 2025.2 was not found.& pause& exit /b 1
rem A very long PYTHONPATH from other tools can trouble Vivado's own start scripts.
set "PYTHONPATH="
call "%V%" -mode tcl -notrace -nojournal -source hw.tcl -log lab.log
pause
