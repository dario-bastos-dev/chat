export const ATTRIBUTE_MODELS = [
  { id: 0, key: 'CONVERSATION' },
  { id: 1, key: 'CONTACT' },
  { id: 2, key: 'DEAL' },
  { id: 3, key: 'COMPANY' },
];

// File attributes hold an uploaded file: filters, automations and forms have
// no input or operator for them, so those surfaces leave them out.
export const FILE_ATTRIBUTE_TYPE = 'file';

export const ATTRIBUTE_TYPES = [
  { id: 0, key: 'TEXT' },
  { id: 1, key: 'NUMBER' },
  { id: 4, key: 'LINK' },
  { id: 5, key: 'DATE' },
  { id: 6, key: 'LIST' },
  { id: 7, key: 'CHECKBOX' },
  { id: 8, key: 'FILE' },
];
