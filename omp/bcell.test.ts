import { expect, test } from 'bun:test'
import { repositoryInUse } from './bcell'

const user = { message: { role: 'user', content: 'go on' } }
const calls = (...commands: string[]) => ({
  message: { role: 'assistant', content: commands.map(command => ({ type: 'toolCall', arguments: { command } })) },
})
const inUse = (...entries: Parameters<typeof repositoryInUse>[0]) =>
  repositoryInUse(entries, '/home/mario/Developer', ['Clot', 'hemog', 'polaris', 'polaris-player'])

test('counts absolute, worktree and relative paths', () => {
  expect(inUse(user, calls('cd ~/Developer/Clot && ls'))).toBe('clot')
  expect(inUse(user, calls('ls ~/Developer/worktrees/hemog/fix-1'))).toBe('hemog')
  expect(inUse(user, calls('echo ok\ncat hemog/README.md'))).toBe('hemog')
})

test('does not take a name that is part of another', () => {
  expect(inUse(user, calls('ls ~/Developer/polaris-player'))).toBe('polaris-player')
  expect(inUse(user, calls('ls ~/Developer/hemog-dist', 'gh repo view mario/hemog', 'cat my-hemog/x'))).toBeUndefined()
})

test('the latest turn that works on a repository wins', () => {
  const chat = [user, { message: { role: 'assistant', content: 'Done.' } }]
  expect(inUse(user, calls('ls hemog/'), user, calls('ls Clot/', 'ls Clot/src', 'ls hemog/'), ...chat)).toBe('clot')
})

test('a passing mention does not count', () => {
  const elsewhere = Array<string>(20).fill('ls /mnt/c/Games')
  expect(inUse(user, calls('ls Clot/', ...elsewhere))).toBeUndefined()
  expect(inUse(user, calls('ls hemog/'), user, calls('ls Clot/', ...elsewhere))).toBe('hemog')
})
