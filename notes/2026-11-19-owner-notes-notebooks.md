# Owner notes, notebooks with an agent inside, from 19 Nov 2026

Each message of the owner about notebooks, word for word. The design is in `docs/TODO.md` section 51. The research is in `research/2026-11-19-jupyter-rust-server.md` and `research/2026-11-19-notebook-agents-prior-art.md`.

## nb-1, 19 Nov 2026: the idea, and the research

> could ahve a claud ein jupyter notebooks running in teh file!!! you say what you wanna say inside each cell (code/markdown/more...) can tag those cells like in cursor when you @ a file with like here it can ref the block. the agent can also suggest stuff but you make it good.. etc..
> add this in the todo.md with rbainstorm this idea
>
> also to parallel reseach on if an agent can do research about the project of jupyter notebook and we can write in rust a fster server for it? right in the app?do they have testing and benchmarks they have we could use for base undertanding of how it works?

Answer: `docs/TODO.md` section 51, and the two research files. No Jupyter server at all: the engine talks to the kernel itself. Not for speed (the time is in Python), but so that no output is lost while the laptop is closed.

## nb-2, 19 Nov 2026: build it

> okay we shuld still build the thing in whatever language then how do we do this

Answer: proposed as part 10, "Notebooks", built as the other parts are: a first try of the kernel, then CONTRACTS-10.md, then cards in four steps (`docs/TODO.md` 51.12). Five calls asked, each with a default (`docs/TODO.md` 51.13).

## nb-3, 19 Nov 2026: put it all in the to-do

> let'a dd all i atelkdda bout and the whole cnovo in todo md

Answer: `docs/TODO.md` 51.13, the whole conversation message by message, with the findings of both research files and the five calls.
