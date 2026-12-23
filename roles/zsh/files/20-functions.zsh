# Ansible 이 관리한다(roles/zsh). 손으로 더할 것은 ~/.zshrc.local 에 둔다.
function unmount_all {
    diskutil list |
    command grep external |
    cut -d ' ' -f 1 |
    while read file
    do
        diskutil unmountDisk "$file"
    done
}
