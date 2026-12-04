# Minecraft command data

Java command completion is generated from Minecraft itself, so it covers every
vanilla command, argument and identifier without hand-written definitions.

## What is generated

`lib/data/generated/` holds two files written by
`tool/minecraft_data/generate.py`:

| File | Contents |
| --- | --- |
| `java_commands.g.dart` | The release number and Minecraft's full command tree: every command, alias, subcommand and argument type. |
| `java_registries.g.dart` | Identifiers per registry: items, blocks, mobs, effects, enchantments, biomes, structures, sounds, particles, advancements, recipes, loot tables and more. |

Both come from the official server's data generator
(`java -DbundlerMainClass=net.minecraft.data.Main -jar server.jar --reports`)
and from the data pack files inside the server jar. Do not edit them by hand.

Descriptions and categories of the most common commands stay hand-written in
`lib/data/java_commands.dart`; every other command takes its syntax from the
tree. Bedrock commands are still defined by hand.

## Automatic updates

The **Update Minecraft data** workflow runs every Monday. It:

1. reads Mojang's version manifest and picks the latest release;
2. downloads that server jar and checks it against Mojang's SHA-1;
3. runs the data generator with the Java version the release asks for;
4. regenerates `lib/data/generated`;
5. when anything changed, opens or updates a pull request from the
   `automation/minecraft-data` branch and enables auto-merge.

The pull request merges once Quality and the CLA check pass, and the merge
deploys the web app. Installed native apps pick the data up with the next app
release. If a check fails, the pull request stays open for review.

Pull requests that change the generator run the same workflow for the release
already committed and fail if the output differs, so generated data always
matches what the generator produces.

Run it by hand from **Actions → Update Minecraft data → Run workflow**,
optionally naming a release.

### The `MINECRAFT_DATA_TOKEN` secret

Pull requests opened with the workflow's built-in token do not start other
workflows, so Quality would never run and the update could never merge. The
workflow therefore uses a fine-grained personal access token:

1. Open **GitHub → Settings → Developer settings → Personal access tokens →
   Fine-grained tokens → Generate new token**.
2. Set the resource owner to the repository owner and choose
   **Only select repositories → admincraft**.
3. Under **Repository permissions**, set **Contents** and **Pull requests** to
   **Read and write**. Leave everything else at no access.
4. Pick an expiry and generate the token.
5. In the repository, open **Settings → Secrets and variables → Actions → New
   repository secret**, name it `MINECRAFT_DATA_TOKEN` and paste the token.

Without the secret the workflow still checks for updates, but fails with a
message saying so when there is something to publish. Renew the token before
it expires.

## Generating locally

Requires Python 3 and the Java version the release needs (Java 25 for 26.x):

```sh
python -I tool/minecraft_data/download_server.py --out-dir /tmp/mc
cd /tmp/mc
java -DbundlerMainClass=net.minecraft.data.Main -jar server.jar --reports --output generated
cd -
python -I tool/minecraft_data/generate.py --version 26.3 \
  --commands /tmp/mc/generated/reports/commands.json \
  --registries /tmp/mc/generated/reports/registries.json \
  --server-jar /tmp/mc/versions/26.3/server-26.3.jar
```

Use the release printed by the first command in place of `26.3`.
