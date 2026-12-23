// The data boundary. Everything the connector stores, shows or queues about a
// person goes through here: names, place and stage, and nothing else.
export const STAGES = [
  'First contact',
  'Second contact',
  'Regular contact',
  'Group meeting',
  'Church meeting',
  'Laboring',
];

export const MAX_FIELD_LENGTH = 200;

/** The four fields as BNPB sends them; anything else in the input is dropped. */
export function publishedContact(raw) {
  if (typeof raw?.id !== 'string' || !raw.id) return null;
  const field = (name) => (typeof raw[name] === 'string' ? raw[name].trim() : '');
  return {
    id: raw.id,
    name: field('name'),
    nickname: field('nickname'),
    location: field('location'),
    stage: field('stage'),
  };
}

/**
 * Validates the editable fields present in a tool call. An empty nickname,
 * location or stage means "clear it"; a name cannot be empty.
 */
export function editableFields(input, where) {
  const fields = {};
  for (const name of ['name', 'nickname', 'location', 'stage']) {
    const value = input?.[name];
    if (value === undefined || value === null) continue;
    if (typeof value !== 'string') throw new Error(`${where}: ${name} must be text.`);
    const text = value.trim().replace(/\s+/g, ' ');
    if (text.length > MAX_FIELD_LENGTH) throw new Error(`${where}: ${name} is longer than ${MAX_FIELD_LENGTH} characters.`);
    if (name === 'name' && !text) throw new Error(`${where}: the name cannot be empty.`);
    fields[name] = name === 'stage' && text ? stageLabel(text, where) : text;
  }
  return fields;
}

function stageLabel(text, where) {
  const stage = STAGES.find((label) => label.toLowerCase() === text.toLowerCase());
  if (!stage) throw new Error(`${where}: stage must be one of ${STAGES.join(', ')}.`);
  return stage;
}

export const displayName = (contact) => contact.name || contact.nickname || 'Unnamed contact';
