---
title: Patch a Stingray game's settings
weight: 24
---

Games built on Autodesk Stingray (formerly Bitsquid) keep their settings in the engine's simplified JSON (SJSON): `key = value` pairs with no commas, usually in a `user_settings.config` inside the Proton prefix.

```nix
{
  programs.steam.config.apps."553850" = {
    name = "Helldivers 2";
    files.prefix.patch."drive_c/users/steamuser/AppData/Roaming/Arrowhead/Helldivers2/user_settings.config" = {
      format = "sjson";
      content = {
        vsync = false;
        screen_resolution = [
          3840
          2160
        ];
        render_settings.upscaling_quality = 1;
      };
    };
  };
}
```

`content` is a nested set matching the file's key value pairs. If missing, it is added to its parent object.

Launch the game once before you patch it so that the settings file exists. A easy way to find the name of a key is to change the setting in game an see what changed in the file.

## Applying and removing

`patch` merges and overrides only the kes you set into the game's file on activation. Removing the entry will put the default setting back.
