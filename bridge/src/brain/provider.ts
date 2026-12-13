// All that is specific to one model. To add another (Gemini CLI, an HTTP API), implement this
// and add it to PROVIDERS in main.ts; agent.ts does the rest.
export interface Turn {
  instructions: string // how to behave; send it in whatever way the model takes instructions
  prompt: string // this question
  image?: string // path to a JPEG for this question
  schema: object // JSON Schema of the answer
  session: string | null // the conversation to continue, or null to start one
  timeoutMs: number
}

export interface TurnResult {
  text: string // the answer: one JSON object
  session: string | null // pass back to continue this conversation
}

export interface Provider {
  // true: nothing is kept on the model's side, so the instructions and memory go with every call
  resendsInstructions?: boolean
  note?: string // added to the instructions: what this model can't do
  check?(): string | null // why it can't start, if it can't
  run(turn: Turn): Promise<TurnResult>
  forget(): void // delete whatever the model's tool keeps about past conversations
}

export class TurnTimeout extends Error {
  constructor() {
    super('timed out')
  }
}
