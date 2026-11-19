#!/usr/bin/env node
import { readFile, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { applyOps } from '../src/ops.js'
import { applyProposal, makeTargetProjection, validateProposal } from '../core/index.js'
import { Store } from '../src/store.js'

function usage() {
  console.error('Inchwise handoff')
  console.error('Usage: media-workbench <export|validate|preview> [file] [--id ITEM_ID] [--target agent|notion|obsidian] [--out FILE]')
  process.exitCode = 2
}

function option(args, name, fallback = null) {
  const index = args.indexOf(name)
  return index >= 0 ? args[index + 1] ?? fallback : fallback
}

const [command, ...args] = process.argv.slice(2)
const root = option(args, '--root', process.env.DSH_MEDIA_WORKBENCH_ROOT || join(process.env.DSH_HOME || join(homedir(), '.dsh'), 'media-desk'))
const store = new Store(root)

if (!command || !['export', 'validate', 'preview'].includes(command)) usage()
else if (command === 'export') {
  const target = option(args, '--target', 'agent')
  const itemId = option(args, '--id')
  const out = option(args, '--out')
  const projection = makeTargetProjection(await store.read(), { target, itemId })
  const text = target === 'obsidian' ? projection.markdown : JSON.stringify(projection, null, 2)
  if (out) await writeFile(out, text)
  else process.stdout.write(`${text}\n`)
} else if (command === 'validate' || command === 'preview') {
  const file = args.find(value => !value.startsWith('--'))
  if (!file) usage()
  else {
    const proposal = JSON.parse(await readFile(file, 'utf8'))
    if (command === 'validate') {
      const result = validateProposal(proposal)
      process.stdout.write(`${JSON.stringify(result, null, 2)}\n`)
      if (!result.ok) process.exitCode = 1
    } else {
      const result = applyProposal(structuredClone(await store.read()), proposal, applyOps)
      process.stdout.write(`${JSON.stringify({ ...result, preview: true }, null, 2)}\n`)
      if (result.status === 'rejected' || result.status === 'conflict') process.exitCode = 1
    }
  }
}
