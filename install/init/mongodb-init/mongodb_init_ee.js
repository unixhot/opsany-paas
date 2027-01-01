//auto
db = db.getSiblingDB('auto')

db.createUser({
  user: 'auto',
  pwd: 'MONGO_AUTO_PASSWORD',
  roles: [
    {
      role: 'readWrite',
      db: 'auto',
    },
  ],
});

//prom
db = db.getSiblingDB('prom')

db.createUser({
  user: 'prom',
  pwd: 'MONGO_PROM_PASSWORD',
  roles: [
    {
      role: 'readWrite',
      db: 'prom',
    },
  ],
});

//kbase
db = db.getSiblingDB('kbase')

db.createUser({
  user: 'kbase',
  pwd: 'MONGO_KBASE_PASSWORD',
  roles: [
    {
      role: 'readWrite',
      db: 'kbase',
    },
  ],
});

//event
db = db.getSiblingDB('event')

db.createUser({
  user: 'event',
  pwd: 'MONGO_EVENT_PASSWORD',
  roles: [
    {
      role: 'readWrite',
      db: 'event',
    },
  ],
});

//llmops
db = db.getSiblingDB('llmops')

db.createUser({
  user: 'llmops',
  pwd: 'MONGO_LLMOPS_PASSWORD',
  roles: [
    {
      role: 'readWrite',
      db: 'llmops',
    },
  ],
});
