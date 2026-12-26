import { out, testing } from './modules.mjs'
import { serve } from './static.mjs'
serve(out, testing ? 4178 : 4177)
