# ExcelBrowser
## Local data profiles

Create `server/profile.ini` (ignored by Git) with `[Profile]` and `Active=work` on separate lines. Use `Active=test` for anonymous fixtures. Both profiles are defined in `server/config.ini`; paths are relative to `server/`. Restart the launcher after changing profiles. Missing or invalid profiles stop startup. Real files belong under `Pat_files/`, which is ignored by Git. Never force-add clinical files. CI selects `test` explicitly and copies fixtures before writing.
