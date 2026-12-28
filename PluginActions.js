.pragma library

function collect(loaded, catalog) {
    const installed = new Map(catalog.filter(entry => entry && typeof entry.id === "string")
        .map(entry => [entry.id, entry]));
    const groups = [];
    for (const id of Object.keys(loaded).sort()) {
        if (!/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(id) || !Array.isArray(loaded[id]))
            continue;
        const methods = Array.from(new Set(loaded[id].filter(method =>
            typeof method === "string" && /^[a-zA-Z][a-zA-Z0-9_]*$/.test(method))));
        const actions = methods.map(name => ({
            key: id + "/" + name,
            name,
            kind: "ipc",
            command: "serpantinum plugin ipc " + id + " " + name,
        }));
        const entry = installed.get(id);
        const contributions = (entry && entry.manifest && entry.manifest.contributes) || {};
        for (const [section, kind] of [["windows", "window"], ["popups", "popup"]]) {
            const surfaces = contributions[section];
            if (!Array.isArray(surfaces)) continue;
            // Opening an autostart window only repeats what the shell already did.
            const names = new Set(surfaces.filter(surface => surface && typeof surface.id === "string"
                && /^[a-z0-9_-]+$/.test(surface.id) && (kind !== "window" || surface.autostart !== true))
                .map(surface => surface.id));
            for (const name of names) {
                actions.push({
                    key: id + "/" + kind + "/" + name,
                    name,
                    kind,
                    command: "serpantinum plugin " + kind + " " + id + " " + name + " open",
                });
            }
        }
        if (actions.length)
            groups.push({id, actions});
    }
    return groups;
}

function buildBindIndex(binds) {
    const index = new Map();
    for (let i = 0; i < binds.length; i++) {
        const bind = binds[i];
        if (bind.type !== "exec" || typeof bind.cmd !== "string") continue;
        const cmd = bind.cmd.trim();
        const method = cmd.match(/^(serpantinum plugin ipc \S+ \S+) /);
        const key = method ? method[1] : cmd;
        if (!index.has(key)) index.set(key, []);
        index.get(key).push(i);
    }
    return index;
}
