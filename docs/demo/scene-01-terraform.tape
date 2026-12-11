Output ".demo-cache/frames/01-terraform.mp4"
Set Shell "bash"
Set FontSize 16
Set FontFamily "DejaVu Sans Mono"
Set Theme "TokyoNight"
Set Width 1200
Set Height 764
Set Padding 20
Set TypingSpeed 15ms

Hide
Type "export PATH=$HOME/.local/bin:$HOME/.cache/iac-tools/bin:$HOME/.cache/iac-tools/venv/bin:$PATH PS1='$ '"
Enter
Type "clear"
Enter
Sleep 300ms
Show

Type "terraform fmt -check -recursive terraform"
Enter
Wait+Line@10s /^\$$/
Sleep 400ms

Type "terraform -chdir=terraform/envs/prod validate"
Enter
Wait+Line@15s /^\$$/
Sleep 500ms

Type "tflint --chdir=terraform/modules/lxc --config=.tflint.hcl -f compact"
Enter
Wait+Line@15s /^\$$/
Sleep 400ms

Type "terraform -chdir=terraform/modules/lxc test"
Enter
Wait+Line@30s /^\$$/
Sleep 2s
