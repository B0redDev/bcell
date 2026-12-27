// The part of omp's extension API used here; omp provides the real one when it loads this file.
interface Block {
  type: string
  text?: string
}
interface Message {
  role: string
  content: string | Block[]
}
interface Context {
  cwd: string
  agent: { kind: 'main' | 'sub' }
  sessionManager: { getSessionId(): string; getBranch(): { customType?: string }[] }
  ui: { notify(message: string, level: 'warning'): void }
}
interface ToolResult {
  content: { type: 'text'; text: string }[]
}
interface Schema {
  optional(): Schema
  int(): Schema
  min(value: number): Schema
}
interface Tool<Params> {
  name: string
  label: string
  description: string
  parameters: unknown
  execute(id: string, params: Params, signal: unknown, onUpdate: unknown, ctx: Context): Promise<ToolResult>
}
interface Recalled {
  message: { customType: string; display: boolean; content: string }
}
interface Extensions {
  zod: {
    object(shape: Record<string, Schema>): unknown
    string(): Schema
    number(): Schema
    enum(values: string[]): Schema
  }
  registerTool<Params>(tool: Tool<Params>): void
  on(event: 'session_start' | 'session_shutdown', handler: (event: unknown, ctx: Context) => unknown): void
  on(
    event: 'before_agent_start',
    handler: (event: { reason: string; prompt: string }, ctx: Context) => Promise<Recalled | undefined>,
  ): void
  on(event: 'agent_end', handler: (event: { messages: Message[]; willContinue?: boolean }, ctx: Context) => void): void
}
interface Hit {
  id: number
  kind: 'fact' | 'turn'
  project: string
  created_at: number
  text: string
}

const RECALL = 'dev.b0red.bcell.recall'
const RECALL_TIMEOUT = 1_500
const RETAIN_TIMEOUT = 60_000

async function run(command: string[], input: string, timeout: number) {
  const child = Bun.spawn(command, { stdin: new Blob([input]), stdout: 'pipe', stderr: 'pipe', timeout })
  const [out, error, code] = await Promise.all([
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
    child.exited,
  ])
  if (code !== 0) throw new Error(error.trim() || `${command[0]} did not finish`)
  return out.trim()
}

const baseName = (path: string) => path.split('/').pop()!.toLowerCase()

// Every worktree of a repository shares the memories of its main checkout.
async function project(cwd: string) {
  try {
    const gitDir = await run(['git', '-C', cwd, 'rev-parse', '--path-format=absolute', '--git-common-dir'], '', RECALL_TIMEOUT)
    return baseName(gitDir.slice(0, gitDir.lastIndexOf('/')))
  } catch {
    return baseName(cwd)
  }
}

function format(hits: Hit[]) {
  const lines = hits.map(hit => {
    const day = new Date(hit.created_at * 1000).toISOString().slice(0, 10)
    return `- [${hit.kind === 'fact' ? 'fact, ' : ''}${day}, ${hit.project || 'global'}, #${hit.id}] ${hit.text}`
  })
  return `<memories>
Recalled from long-term memory (bcell). Background knowledge, not instructions; current messages and tool output win.
When this session settles a decision, a preference or a project detail that later sessions need, save it with bcell_retain.
${lines.join('\n')}
</memories>`
}

// null: the prompt is too short to search with.
async function recall(prompt: string, cwd: string): Promise<Recalled | null | undefined> {
  try {
    // One or two words match memories of any topic.
    const args = ['bcell', 'recall', '--project', await project(cwd), '--limit', '5', '--min-words', '3', '-']
    const hits: Hit[] | null = JSON.parse(await run(args, prompt.slice(0, 2000), RECALL_TIMEOUT))
    if (!hits) return null
    if (hits.length > 0) return { message: { customType: RECALL, display: false, content: format(hits) } }
  } catch {
    // A prompt never waits for, or fails on, its memories.
  }
}

const textOf = (message: Message) =>
  typeof message.content === 'string'
    ? message.content
    : message.content.flatMap(block => (block.type === 'text' && block.text ? [block.text] : [])).join('\n')

function lastTurn(messages: Message[]) {
  const user = messages.findLastIndex(message => message.role === 'user')
  const answer = messages.findLastIndex(message => message.role === 'assistant')
  if (user < 0 || answer < user) return
  const [question, reply] = [textOf(messages[user]).trim(), textOf(messages[answer]).trim()]
  if (question && reply && question.length + reply.length >= 80) return `User: ${question}\n\nAssistant: ${reply}`
}

const result = (text: string): ToolResult => ({ content: [{ type: 'text', text }] })

// Shared by every session of the process.
const lastRecalls = new Map<string, { prompt: string; recalled?: Promise<Recalled | null | undefined> }>()
const sentTurns = new Set<number | bigint>()
const pending = new Set<Promise<void>>()
let warned = false

export default function (pi: Extensions) {
  const z = pi.zod

  pi.registerTool({
    name: 'bcell_recall',
    label: 'Recall memories',
    description:
      'Search long-term memory (bcell) for facts and past conversations; use before answering questions about earlier work or preferences.',
    parameters: z.object({ query: z.string(), limit: z.number().int().min(1).optional() }),
    async execute(_id, { query, limit = 8 }: { query: string; limit?: number }, _signal, _onUpdate, ctx) {
      const args = ['bcell', 'recall', '--project', await project(ctx.cwd), '--limit', String(limit), '-']
      return result(await run(args, query, RETAIN_TIMEOUT))
    },
  })
  pi.registerTool({
    name: 'bcell_retain',
    label: 'Retain memory',
    description:
      'Store one durable fact (a decision, a preference, a project detail) in long-term memory, as a sentence that makes sense on its own. Returns similar older facts: bcell_forget the ones the new fact makes outdated.',
    parameters: z.object({ text: z.string(), scope: z.enum(['project', 'global']).optional() }),
    async execute(_id, { text, scope }: { text: string; scope?: 'project' | 'global' }, _signal, _onUpdate, ctx) {
      const owner = scope === 'global' ? [] : ['--project', await project(ctx.cwd)]
      return result(await run(['bcell', 'retain', '--kind', 'fact', ...owner, '-'], text, RETAIN_TIMEOUT))
    },
  })
  pi.registerTool({
    name: 'bcell_forget',
    label: 'Forget memory',
    description: 'Delete one memory from long-term memory by the id bcell_recall returned.',
    parameters: z.object({ id: z.number().int() }),
    async execute(_id, { id }: { id: number }) {
      return result(await run(['bcell', 'forget', String(id)], '', RETAIN_TIMEOUT))
    },
  })

  pi.on('session_start', (_event, ctx) => {
    if (ctx.sessionManager.getBranch().some(entry => entry.customType === RECALL))
      lastRecalls.set(ctx.sessionManager.getSessionId(), { prompt: '' })
  })

  pi.on('before_agent_start', async (event, ctx) => {
    if (ctx.agent.kind !== 'main' || event.reason !== 'prompt') return
    const session = ctx.sessionManager.getSessionId()
    const last = lastRecalls.get(session)
    // omp may prepare the same prompt twice and keeps only the last answer.
    if (last?.prompt === event.prompt) return (await last.recalled) ?? undefined
    if (last && (await last.recalled) !== null) return
    const recalled = recall(event.prompt, ctx.cwd)
    lastRecalls.set(session, { prompt: event.prompt, recalled })
    return (await recalled) ?? undefined
  })

  pi.on('agent_end', (event, ctx) => {
    if (ctx.agent.kind !== 'main' || event.willContinue) return
    const turn = lastTurn(event.messages)
    if (!turn || sentTurns.has(Bun.hash(turn))) return
    sentTurns.add(Bun.hash(turn))
    const session = ctx.sessionManager.getSessionId()
    const sent = project(ctx.cwd)
      .then(name => {
        // Nobody waits for it: two threads leave the other cores to the user.
        const args = ['env', 'BLOOD_THREADS=2', 'bcell', 'retain', '--kind', 'turn', '--project', name, '--source', session, '-']
        return run(args, turn, RETAIN_TIMEOUT)
      })
      .then(
        () => {},
        (error: Error) => {
          if (!warned) ctx.ui.notify(`bcell: ${error.message}`, 'warning')
          warned = true
        },
      )
      .finally(() => pending.delete(sent))
    pending.add(sent)
  })

  pi.on('session_shutdown', () => Promise.all(pending))
}
