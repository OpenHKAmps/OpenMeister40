/// Native MIDI drivers do not use browser capabilities or site permissions.
const hasMidiApi = true;

bool isMidiPermissionDenied(Object error) => false;
