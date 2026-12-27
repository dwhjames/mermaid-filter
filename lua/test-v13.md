# Spike 2 test document (mermaid v13-beta, server-rendered)

## Flowchart with click, caption and fig id

```{.mermaid #fig:demo caption="A <diagram>"}
flowchart LR
    A[Start <x>] --> B
    click B "https://example.org" "Tooltip"
```

## Sequence, dark theme via attribute

```{.mermaid theme=dark}
sequenceDiagram
    Alice->>John: Hello John, how are you?
    John-->>Alice: Great!
```

## gitGraph, id without caption

```{.mermaid #gitdemo}
gitGraph
    commit
    commit
    branch develop
    checkout develop
    commit
    checkout main
    merge develop
```

## UTF-8 / Japanese

```{.mermaid}
sequenceDiagram
    participant M as "試験機"
    participant O as "操作者"
    O->>M: "起動"
```

## Width constraint

```{.mermaid width=300}
graph TD
    A --> B
    B --> C
```

## ASCII via format= (HTML output, but ASCII art)

```{.mermaid format=ascii}
flowchart LR
    A --> B
```

## Invalid diagram (build must still succeed; source is left as a code block)

```{.mermaid}
this is not a diagram {{{
```

## Non-mermaid code block (must be untouched)

```js
const x = 1 < 2;
```

## Duplicate of the first diagram (exercises the cache)

```{.mermaid}
flowchart LR
    A[Start <x>] --> B
    click B "https://example.org" "Tooltip"
```
