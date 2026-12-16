## What changes

<!-- One or two sentences. What does the infrastructure do after this that it
did not do before? -->

## Why

<!-- The reason, not the mechanism. -->

## The plan

<!-- CI posts a plan for both environments and updates the comment in place.
Read both before approving: a change meant for nonprod that also appears in
prod's plan is the thing this section exists to catch. -->

- [ ] I have read the plan for **nonprod**
- [ ] I have read the plan for **prod**
- [ ] Nothing in either plan destroys or replaces something I did not intend

## Checks

- [ ] `make check` passes locally
- [ ] If a module changed, it is still called correctly from `modules/environment`
- [ ] If a variable was added, it has a `description` and, where it can be wrong, a `validation`
- [ ] If a check was skipped in `.checkov.yml`, the skip carries a reason

## Anything that needs doing by hand

<!-- A new secret to populate, a task to run once, a GitHub secret to set.
Say so here or it will be discovered during the apply. -->
