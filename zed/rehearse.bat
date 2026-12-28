@echo off
rem Double-click to check everything for the lab that can be checked without the board. About a minute.
cd /d "%~dp0"
set "V="
for %%D in (C D E F) do for %%P in (Xilinx AMDDesignTools) do if exist "%%D:\%%P\2025.2\Vivado\bin\vivado.bat" set "V=%%D:\%%P\2025.2\Vivado\bin\vivado.bat"
if not defined V echo Vivado 2025.2 was not found.& pause& exit /b 1
rem A very long PYTHONPATH from other tools can trouble Vivado's own start scripts.
set "PYTHONPATH="
echo Checking. About a minute.
call "%V%" -mode batch -notrace -nojournal -source rehearse.tcl -log rehearse.log > nul 2>&1
findstr /B /C:"LEMMA" rehearse.log
pause
