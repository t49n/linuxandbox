# # arch.md

## ## wslでのarchlinux環境構築

- wsl --install -d archlinux
- pacman -Syu
- pacman -S sudo git gvim xclip openssh
- useradd -m -G wheel -s /bin/bash ユーザー名
- passwd ユーザー名
- EDITOR=vim visudo
- ssh-keygen -t ed25519
- ssh-add ~/.ssh/id_ed25519
- cat .ssh/id_ed25519.pub
- sudo pacman -S keychain
- eval "$(keychain --eval id_ed25519)"

## ## apt -> pacman

-  install <pkg>      -> pacman -S <pkg>
-  reinstall <pkg>    -> pacman -S <pkg>
-  remove <pkg>       -> pacman -R <pkg>
-  purge <pkg>        -> pacman -Rns <pkg>
-  autoremove         -> pacman -Rns $(pacman -Qdtq)
-  update             -> pacman -Sy
-  upgrade            -> pacman -Syu
-  full-upgrade       -> pacman -Syu
-  search <word>      -> pacman -Ss <word>
-  show/info <pkg>    -> pacman -Si <pkg>
-  list               -> pacman -Sl
-  list --installed   -> pacman -Q
-  list --upgradable  -> pacman -Qu
-  depends <pkg>      -> pactree <pkg>
-  rdepends <pkg>     -> pactree -r <pkg>
-  clean              -> pacman -Scc
-  autoclean          -> pacman -Sc
-  policy <pkg>       -> pacman -Si <pkg>
-  download <pkg>     -> pacman -Sw <pkg>
-  -f install         -> pacman -Syu

## ## Hyper-Vでのarchlinux環境構築

