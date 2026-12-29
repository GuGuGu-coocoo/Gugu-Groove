import os
import shutil
import uuid


def publish_file(source, destination):
    if os.name != "nt":
        source.replace(destination)
        return
    # A rename out of a private Windows temp directory retains its ACL.
    # Create a new file in the destination so the desktop player inherits access.
    sibling = destination.with_name(f".{destination.name}-{uuid.uuid4().hex}.tmp")
    try:
        with source.open("rb") as src, sibling.open("xb") as dst:
            shutil.copyfileobj(src, dst)
        sibling.replace(destination)
    finally:
        sibling.unlink(missing_ok=True)
