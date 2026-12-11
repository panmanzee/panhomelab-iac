Output ".demo-cache/frames/02-ansible.mp4"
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

Type "yamllint -s ."
Enter
Wait+Line@10s /^\$$/
Sleep 400ms

Type "cd ansible && ansible-lint 2>&1 | grep -v ^WARNING"
Enter
Wait+Line@180s /^\$$/
Sleep 800ms

Type 'for inv in sandbox prod-pct workhub-local host-local; do echo "[$inv]"; ansible-playbook -i inventories/$inv/hosts.yml site.yml --syntax-check; done'
Enter
Wait+Line@45s /^\$$/
Sleep 2s
