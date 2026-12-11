Output ".demo-cache/frames/03-tests.mp4"
Set Shell "bash"
Set FontSize 16
Set FontFamily "DejaVu Sans Mono"
Set Theme "TokyoNight"
Set Width 1200
Set Height 764
Set Padding 20
Set TypingSpeed 15ms

Hide
Type "export PATH=$HOME/.local/bin:$HOME/.cache/iac-tools/bin:$HOME/.cache/iac-tools/venv/bin:$PATH ANSIBLE_COLLECTIONS_PATH=$PWD/ansible/.ansible/collections ANSIBLE_PYTHON_INTERPRETER=auto_silent PYTHONWARNINGS=ignore PS1='$ '"
Enter
Type "clear"
Enter
Sleep 300ms
Show

Type "bash tests/state-backup.test.sh"
Enter
Wait+Line@20s /^\$$/
Sleep 800ms

Type "bash tests/hub.test.sh"
Enter
Wait+Line@30s /^\$$/
Sleep 800ms

Type "bash tests/monitoring.test.sh"
Enter
Wait+Line@30s /^\$$/
Sleep 2s
