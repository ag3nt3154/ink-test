A **bold** word, an *italic* word, `code` and $x^2$. Old text: x² + y₁ = α, 10⁻³ⁿ.

1. First step
2. Second step with a long text that must go to the next line, because it does not fit in the width of the panel.
   - a point below it
- [ ] a task

> A quote of the textbook.

```python
def binary_search(items, target):
    lo, hi = 0, len(items) - 1
    while lo <= hi:            # the range still has items
        mid = (lo + hi) // 2
        if items[mid] == target:
            return mid
        elif items[mid] < target:
            lo = mid + 1
        else:
            hi = mid - 1
    return "not found"
```

| Function | Last step | Rule |
|---|---|---|
| $x\sin x$ | multiply $x$ by $\sin x$ | product |
| $\sin(x^2)$ | take the sine | chain |
| $x\sin(x^2)$ | multiply $x$ by $\sin(x^2)$, and this cell has a long text to test the width | product, then chain |

---
See [p. 12] for the proof.
