### The big picture
The derivative measures how fast an output changes when the input changes a little. Most functions are built from simple ones, mainly by **multiplying** them or by putting one **inside** another. The product rule handles the first case, the chain rule the second. So the first question is always: *how is this function built?* Your notes contain both rules, and both are stated correctly, including the chain rule you marked with "??".

### Product rule: two factors, two terms
$$(fg)' = f'g + fg'$$

**Why it is true.** Think of $fg$ as the area of a rectangle with sides $f$ and $g$. When $x$ changes a little, *both* sides change, so the area gains two strips.

```sketch
<svg viewBox="0 0 360 210">
<rect x="70" y="60" width="150" height="100" fill="#e8f0fe" stroke="#1a4e9c" stroke-width="1.5"/>
<rect x="220" y="60" width="40" height="100" fill="#fde2c8" stroke="#b85c00" stroke-width="1.5"/>
<rect x="70" y="30" width="150" height="30" fill="#d5f0d8" stroke="#2a7a35" stroke-width="1.5"/>
<rect x="220" y="30" width="40" height="30" fill="#eeeeee" stroke="#777777" stroke-width="1.5"/>
<text x="135" y="115" font-size="13" fill="#1a4e9c">f · g</text>
<text x="225" y="115" font-size="13" fill="#b85c00">Δf·g</text>
<text x="130" y="50" font-size="13" fill="#2a7a35">f·Δg</text>
<text x="140" y="180" font-size="13" fill="#222222">f</text>
<text x="232" y="180" font-size="13" fill="#222222">Δf</text>
<text x="50" y="115" font-size="13" fill="#222222">g</text>
<text x="42" y="50" font-size="13" fill="#222222">Δg</text>
<text x="270" y="50" font-size="13" fill="#555555">tiny: Δf·Δg</text>
</svg>
```

$$\Delta(fg) = \Delta f\, g + f\,\Delta g + \Delta f\,\Delta g$$

Divide by $\Delta x$ and let $\Delta x \to 0$. The strips become $f'g$ and $fg'$. The corner vanishes because it is a product of *two* small changes.

**Example (yours): $x\sin x$.** Take $f = x$ and $g = \sin x$, so $f' = 1$ and $g' = \cos x$.

$$(x\sin x)' = \underbrace{1\cdot\sin x}_{f'g} + \underbrace{x\cos x}_{fg'} = \sin x + x\cos x$$

**To keep the 2nd term:** write $f, g, f', g'$ in a small list first. Each factor gets *one turn* at being differentiated, so two factors give two terms.

### Chain rule: a function inside a function
$$\big(f(g(x))\big)' = f'(g(x))\cdot g'(x)$$

In words: the derivative of the outside, *with the inside left untouched*, times the derivative of the inside.

**Why it is true.** Rates multiply along a chain. If $g$ changes 3 times as fast as $x$, and $f$ changes 2 times as fast as $g$, then $f$ changes $2\cdot 3 = 6$ times as fast as $x$.

```sketch
<svg viewBox="0 0 360 110">
<rect x="20" y="40" width="50" height="36" fill="#e8f0fe" stroke="#1a4e9c" stroke-width="1.5"/>
<rect x="150" y="40" width="60" height="36" fill="#fde2c8" stroke="#b85c00" stroke-width="1.5"/>
<rect x="280" y="40" width="65" height="36" fill="#d5f0d8" stroke="#2a7a35" stroke-width="1.5"/>
<line x1="70" y1="58" x2="148" y2="58" stroke="#222222" stroke-width="1.5" marker-end="arrow"/>
<line x1="210" y1="58" x2="278" y2="58" stroke="#222222" stroke-width="1.5" marker-end="arrow"/>
<text x="41" y="63" font-size="13" fill="#1a4e9c">x</text>
<text x="167" y="63" font-size="13" fill="#b85c00">g(x)</text>
<text x="290" y="63" font-size="13" fill="#2a7a35">f(g(x))</text>
<text x="85" y="46" font-size="13" fill="#222222">× g′(x)</text>
<text x="215" y="30" font-size="13" fill="#222222">× f′(g(x))</text>
</svg>
```

**Example (added, your notes have none): $\sin(x^2)$.** The outside is $f(u) = \sin u$ and the inside is $g(x) = x^2$.

$$\big(\sin(x^2)\big)' = \underbrace{\cos(x^2)}_{f'(g(x))}\cdot\underbrace{2x}_{g'(x)} = 2x\cos(x^2)$$

The cosine still contains $x^2$, not $x$ and not $2x$.

### Which rule do I need?
Ask what you would do **last** if you calculated the value for a given $x$.

| Function | Last step | Rule |
|---|---|---|
| $x\sin x$ | multiply $x$ by $\sin x$ | product |
| $\sin(x^2)$ | take the sine | chain |
| $x\sin(x^2)$ | multiply $x$ by $\sin(x^2)$ | product, then chain for $g'$ |

**Example with both: $x\sin(x^2)$.** Take $f = x$ and $g = \sin(x^2)$, so $f' = 1$ and, from the previous section, $g' = 2x\cos(x^2)$.

$$\big(x\sin(x^2)\big)' = \sin(x^2) + x\cdot 2x\cos(x^2) = \sin(x^2) + 2x^2\cos(x^2)$$

### Open points
- **The 2nd term of the product rule.** You wrote that you always forget it. Test yourself with $x\cdot x$: the rule must give $2x$, and with only one term you get $x$.
- **The "??" at the chain rule.** The formula is right. The notes do not say whether your doubt is about *why* it holds or *how* to use it. Try $(3x+1)^2$ with the chain rule, then expand it and differentiate again. The results must agree.
- **Conditions.** The notes do not mention that $f$ and $g$ must be differentiable: for the chain rule, $g$ at $x$ and $f$ at $g(x)$.

### Can you explain it?
1. In the rectangle picture, which strip is the term you tend to forget, and what would it mean for $g$ if that strip were missing?
2. Why does the corner $\Delta f\,\Delta g$ disappear in the limit, but the two strips do not?
3. Why is $f'$ evaluated at $g(x)$ in the chain rule, and not at $x$?
4. How do $\sin(x^2)$ and $(\sin x)^2$ differ in their outside and inside functions, and what are their derivatives?
5. $(\sin x)^2$ is also $\sin x\cdot\sin x$. Do the product rule and the chain rule give the same result?
6. What would the product rule look like for three factors $fgh$, and why?
