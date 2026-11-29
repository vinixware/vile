"""Independent WM trace oracle: dictionary clients and named state fields."""
from dataclasses import dataclass, field

MOD = 1_000_000_007

@dataclass
class WM:
    seed: int
    clients: dict = field(init=False)
    focus: int = field(init=False)
    workspace: int = field(init=False)
    ticks: int = 0
    commands: int = 0
    geometry: int = 0
    config: int = 0
    hooks: int = 0

    def __post_init__(self):
        self.clients = {i: [i % 4, 0, 0, 0, 0, 1] for i in range(64)}
        self.focus, self.workspace = self.seed % 64, self.seed % 4

    def command(self, window, code):
        self.commands = (17 * self.commands + 3 * window + code) % MOD
        if window in self.clients:
            self.clients[window][5] = (self.clients[window][5] + code) % 256

    def focus_from(self, start):
        candidates = [(start + step) % 64 for step in range(64)]
        self.focus = next((i for i in candidates if i in self.clients and self.clients[i][0] == self.workspace), -1)

    def switch(self, workspace):
        self.workspace = workspace % 4
        self.focus_from(self.focus + 1)

    def move(self, window, workspace):
        if window in self.clients:
            self.clients[window][0] = workspace % 4
            if window == self.focus and self.clients[window][0] != self.workspace:
                self.focus_from(window + 1)
        self.command(window, 3)

    def layout(self, frame):
        visible = [i for i in sorted(self.clients) if self.clients[i][0] == self.workspace]
        width, gap = 1280 + 8 * self.seed, 4 + self.config % 5
        master = width * 3 // 5
        for rank, window in enumerate(visible):
            if len(visible) == 1 or frame % 2:
                box = [gap, gap, width - 2 * gap, 720 - 2 * gap]
            elif rank == 0:
                box = [gap, gap, master - 2 * gap, 720 - 2 * gap]
            else:
                height = 720 // (len(visible) - 1)
                box = [master + gap, gap + (rank - 1) * height, width - master - 2 * gap, height - 2 * gap]
            self.clients[window][1:5] = box
        self.geometry = (self.geometry + len(visible) * 97 + frame) % MOD

    def event(self, kind, window, payload):
        self.ticks += 1
        if kind == 0: self.focus_from(window)
        elif kind == 1: self.switch(payload)
        elif kind == 2: self.move(window, payload)
        elif kind == 3: self.command(window, payload)
        elif kind == 4: self.layout(payload)
        elif kind == 5: self.clients[window] = [payload % 4, 0, 0, 0, 0, 1]
        elif kind == 6:
            self.clients.pop(window, None)
            if self.focus == window: self.focus_from(window + 1)
        else: self.hooks += payload

    def loaded(self, generation, window):
        self.config = generation
        self.command(window, 16 + generation)
        binding = window % 32
        if binding < 16: self.command(window, (binding + 1) * 3 + generation)

    def score(self):
        fields = [self.focus, self.workspace, self.ticks, self.commands, self.geometry,
                  len(self.clients), self.config, self.hooks, self.seed]
        for window in range(64):
            fields.extend([window, *self.clients[window]] if window in self.clients else [257])
        h = 19
        for value in fields: h = (h * 33 + value) % MOD
        return h

def deliver(wm, counts, window, code):
    for i in range(4):
        counts[i] += 1
        wm.command(window, i + 1 + code + counts[i])
        wm.hooks += counts[i]
        if code % (i + 3) == 0: break

def expected(name, seed):
    wm, counts, generation = WM(seed), [0] * 4, 0
    if name == 'callback-chain':
        for i in range(4096 + 8 * seed): wm.command((13 * i + seed) % 64, i % 31 + seed + 4)
    elif name == 'event-dispatch':
        for i in range(512 + 8 * seed): wm.event((5 * i + seed) % 8, (13 * i + seed) % 64, (7 * i + seed) % 97)
    elif name == 'focus-cycle':
        for i in range(2048 + 8 * seed):
            if i % 17 == 0: wm.switch(i + seed)
            wm.focus_from(17 * i + seed)
            wm.command(max(0, wm.focus), 1)
    elif name == 'tiling-layout':
        for i in range(48 + seed): wm.switch(i + seed); wm.layout(i)
    elif name == 'workspace-move':
        for i in range(1024 + 8 * seed):
            wm.move((11 * i + seed) % 64, i + seed)
            if i % 31 == 0: wm.switch(i // 31)
    elif name == 'keybindings':
        for i in range(512 + 8 * seed):
            binding = (7 * i + seed) % 8 + 8 * ((i // 8 + seed) % 4)
            wm.command((13 * i + seed) % 64, (binding + 1) * 3 + seed)
    elif name == 'hooks':
        for i in range(1024 + 8 * seed): deliver(wm, counts, (7 * i + seed) % 64, i % 13)
    elif name == 'lifecycle':
        for i in range(1024 + 8 * seed):
            window = (13 * i + seed) % 64
            if i % 3 == 0:
                wm.clients.pop(window, None)
                if wm.focus == window: wm.focus_from(window + 1)
            else: wm.clients[window] = [(i + seed) % 4, 0, 0, 0, 0, 1]
            if i % 16 == 0: wm.focus_from(window)
    elif name == 'macro-config':
        for generation in range(8 + seed):
            for i in range(32): wm.command((i + seed) % 64, (i + 1) * 3 + seed + generation)
            wm.config += 1
    elif name == 'config-load-tree':
        for generation in range(1, 5 + seed):
            for window in range(16): wm.loaded(generation, window)
    elif name in ('reload-live', 'session-replay'):
        session = name == 'session-replay'
        for i in range((256 if session else 512) + 8 * seed):
            window, payload = (13 * i + seed) % 64, (7 * i + seed) % 97
            if i % (64 if session else 128) == 0:
                old = generation
                generation += 1
                wm.loaded(generation, window)
                if old: wm.command(window, 16 + old)
            wm.event((5 * i + seed) % 8, window, payload)
            if session:
                if i % 5 == 0:
                    binding = window % 32
                    if binding < 16: wm.command(window, (binding + 1) * 3 + generation)
                if i % 16 == 0: wm.layout(i)
                if i % 7 == 0: deliver(wm, counts, window, payload % 13)
    else: raise ValueError(name)
    return wm.score()
