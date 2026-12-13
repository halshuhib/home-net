@echo off
chcp 65001 >nul
cd /d %~dp0
python home_net_gateway.py
pause
