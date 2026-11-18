---
name: pycharm-hide-venv-prompt
description: PyCharm 提示符去括号
alwaysApply: false
---

# PyCharm 提示符去括号

保留虚拟环境（`PATH` 里仍有 `.venv/bin`），只去掉提示符前面的 `(env-name)`。

## 不要做的

- 不要只改 `.idea/terminal.xml` 或 PyCharm `options/terminal.xml`。PyCharm 在 `.zshrc` **之后** 才 `source activate`，这些文件经常被忽略或重启后丢掉。
- 不要关掉 PyCharm 的 **Activate virtualenv**。关掉后 `streamlit` 等命令会不在 `PATH` 里。
- 不要改 `~/.oh-my-zsh/themes/agnoster.zsh-theme`。主题更新会覆盖。
- 不要只设 `VIRTUAL_ENV_DISABLE_PROMPT=1`。activate 不再改 `PS1` 之后，agnoster 反而会自己画括号。

## 根因（两层）

1. **`.venv/bin/activate`**：`VIRTUAL_ENV_DISABLE_PROMPT` 未设置时，执行 `PS1="(${VIRTUAL_ENV_PROMPT}) ${PS1-}"`。名字来自 `pyvenv.cfg` 的 `prompt`（uv 常用项目名，不是 `.venv`）。
2. **agnoster**：`prompt_virtualenv` 在 **同时存在** `VIRTUAL_ENV` 和 `VIRTUAL_ENV_DISABLE_PROMPT` 时，画 `(`basename $VIRTUAL_ENV`)`。

启动顺序：zsh 读完 `.zshrc` → PyCharm 再 `source activate`。所以必须在 `.zshrc` 里导出变量，并覆盖主题函数。

## 改 `~/.zshrc`

在 `source $ZSH/oh-my-zsh.sh` **之前**：

```zsh
# Keep venv active, but do not prepend "(env-name)" to the prompt.
export VIRTUAL_ENV_DISABLE_PROMPT=1
```

在 `source $ZSH/oh-my-zsh.sh` **之后**：

```zsh
# Agnoster draws the venv name when VIRTUAL_ENV_DISABLE_PROMPT is set; hide it.
prompt_virtualenv() { }
```

其它主题若也画 venv 段，同样覆盖对应函数。

## 生效

用户必须新开一个终端标签（不必重启 IDE）。预期：

```text
shang@host  ~/GitHub/python_templet_project   develop ●✚ 
```

不再出现 `(python-templet-project)`。

## 验证

```zsh
zsh -ic 'source .venv/bin/activate; echo "DISABLE=$VIRTUAL_ENV_DISABLE_PROMPT"; echo "PS1=[$PS1]"; typeset -f prompt_virtualenv'
```

通过条件：`DISABLE=1`，`PS1` 不含 `(python-templet-project)`，`prompt_virtualenv` 为空函数。
