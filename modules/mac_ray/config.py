def can_build(env, platform):
    return platform == "macos" and env["arch"] == "arm64" and env["metal"]


def configure(env):
    pass


def is_enabled():
    return False
