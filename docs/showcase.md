# Showcase: what one application lets the others read

An application's tables are its own business, and it changes them freely. What it opens to the
others is its **showcase**: a separate schema, named `<schema>_api`, holding only views and
functions. So the others need to hear only about a change to the showcase.

The schema is created by the application's file in `apps/` and filled by the application's own
migrations. A reader gets no access to the schema that holds the tables.

Two things to know when writing a showcase:

- A view reads the tables with the rights of its owner, so a reader of the view needs nothing on
  the tables. Leave it that way (do not set `security_invoker`).
- A function that reads the tables must be `security definer` with a fixed `search_path`.

## Reading a showcase

The reader declares it in the header of its own file, and writes no grant:

```sql
-- reads:      chat-archiver
```

`./apply.sh` then makes the reader's role a member of the producer's reader role
(`<showcase>_reader`), and takes the membership away again when the line is gone. The header is the
only place where a read exists. `./consumers.sh <application>` lists who reads an application, with
the repository of each reader.

## Changing a showcase

- **Adding** a view, a function or a column at the end of a view is free.
- **Changing or removing** anything is done by a new version beside the old one (`v_messages_v2`
  next to `v_messages`). The old one stays until an end date, and that date is written in the
  description of the pull request, which every reader receives.

## How a reader hears about it

This part is new: the workflow has not had a real run yet.

1. **The producer keeps a snapshot of its showcase in its repository.** Its tests, after the
   migrations, write the result of the three queries below to a file and fail when the committed
   file differs. So every change to the showcase, whichever migration caused it, shows up as a
   change of one file in a pull request. Definitions are part of the snapshot on purpose: a view
   that keeps its columns but changes its filter is a change for its readers too.

   ```sql
   -- columns of every view
   select c.relname, a.attnum, a.attname, format_type(a.atttypid, a.atttypmod)
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   join pg_attribute a on a.attrelid = c.oid
   where n.nspname = '<showcase>' and c.relkind in ('v', 'm')
     and a.attnum > 0 and not a.attisdropped
   order by c.relname, a.attnum;

   -- definition of every view
   select c.relname, pg_get_viewdef(c.oid, true)
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = '<showcase>' and c.relkind in ('v', 'm')
   order by c.relname;

   -- every function, whole
   select pg_get_functiondef(p.oid)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = '<showcase>' and p.prokind = 'f'
   order by p.proname, pg_get_function_identity_arguments(p.oid);
   ```

2. **A workflow in the producer's repository calls the one in this repository** whenever a pull
   request changes that file:

   ```yaml
   name: Showcase change
   on:
     pull_request:
       types: [opened, reopened, ready_for_review, synchronize]
       paths: ["<path of the snapshot file>"]
   jobs:
     notify:
       uses: <owner>/<this repository>/.github/workflows/showcase-change.yml@main
       with:
         app: <application>
         platform-repository: <owner>/<this repository>
       secrets:
         token: ${{ secrets.SHOWCASE_NOTIFY_TOKEN }}
   ```

   It opens one issue, labelled `db-contract-change`, in the repository of every reader, with a
   link to the pull request and its description. A second push to the same pull request does not
   open a second issue; it refreshes the text of the first. Pull requests from forks are skipped:
   they get no secrets.

The token must be able to read this repository and to write issues in the repository of every
reader. That repository is taken from `-- repository:` in the reader's file here, or from the
optional input `repositories` (a JSON object, application name to `owner/name`) when repository
names are to stay out of this repository.

If this repository is private, let the others use its workflows: on GitHub, *Settings*, *Actions*,
*General*, *Access*.
