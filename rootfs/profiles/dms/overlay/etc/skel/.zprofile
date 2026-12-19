# With zsh as the login shell (chsh -s /usr/bin/zsh), do what bash does at
# login: ~/.bash_profile reads ~/.profile and starts the desktop on tty1.
[ -f ~/.bash_profile ] && emulate sh -c '. ~/.bash_profile'
