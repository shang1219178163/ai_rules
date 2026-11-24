---
name: python-versions
description: Python 3.13 新语法约定。编写或评审 Python 代码、回答 Python 语法与写法问题时使用。
globs: "**/*.py"
alwaysApply: false
paths:
  - "**/*.py"
---
# Python 版本约定

1. 我的 Python 版本是 3.13，写代码和给建议时**优先使用新语法**，不要为兼容旧版本退回老写法。
2. 泛型用 PEP 695：`class Box[T]`、`def first[T](x: list[T]) -> T`、`type Alias[T] = list[T]`，不使用 `TypeVar(...)` + `Generic[T]`。
3. 返回自身类型用 `typing.Self`；`Callable`、`Iterable` 等改从 `collections.abc` 导入（PEP 585）。
4. 其余可优先考虑：`match` 语句、`typing.override`、`warnings.deprecated`、`itertools.batched`、字典合并 `|`、f-string 的新格式能力。
5. 只在用户要求时重构存量文件，不要顺手大改无关代码。

## 细则

### 1. PEP 695 泛型

```python
class Box[T]:
    def __init__(self, value: T) -> None:
        self.value = value

def first[T](items: list[T]) -> T:
    return items[0]

type Matrix[T] = list[list[T]]
```

- 有约束时直接用 PEP 695 的 bound：`class Repo[T: BaseModel]`。
- 内置容器注解直接写 `list[T]` / `dict[K, V]` / `tuple[int, str]`，不用 `List` / `Dict` / `Tuple`。

### 2. Self 与标准库导入

```python
from collections.abc import Callable, Iterable
from typing import Self

class Builder:
    def add(self, item: str) -> Self:
        self.items.append(item)
        return self

def apply_all(func: Callable[[int], int], values: Iterable[int]) -> list[int]:
    return [func(v) for v in values]
```

- `Mapping`、`Sequence`、`Iterator` 等同样从 `collections.abc` 导入。
- 不要用 `"ClassName"` 字符串前向引用来表示返回自身类型。

### 3. 新特性清单

- `match` 语句做结构化分支，替代长 `if/elif` 链
- `typing.override` 标记覆写父类方法
- `warnings.deprecated` 标记弃用 API
- `itertools.batched` 分批处理，替代手写切片分组
- 字典合并 / 更新用 `|` / `|=`
- f-string 的新格式能力（嵌套同类引号、复用表达式、多行）
- 有明确收益时可用：`asyncio.TaskGroup`、`ExceptionGroup` / `except*`、`Path.walk()`

### 4. 存量代码

新写代码遵守以上约定；老代码只在局部改动时保持原有风格，不顺手重排、不批量替换老写法。
