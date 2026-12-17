# Activer KVM

QEMU est nettement plus rapide avec KVM qu'avec TCG (émulation logicielle). Les scripts du projet choisissent seuls (`qemu_accel`) : KVM si `/dev/kvm` est utilisable, sinon TCG avec un message qui dit quoi corriger. Ce guide explique comment obtenir KVM sur un hôte AMD-V.

## 1. Vérifier l'état

```bash
ls -l /dev/kvm            # le périphérique existe-t-il ?
lsmod | grep kvm          # kvm_amd et kvm sont-ils chargés ?
id -nG | tr ' ' '\n' | grep -x kvm   # êtes-vous dans le groupe kvm ?
```

## 2. `/dev/kvm` absent : charger `kvm_amd`

Chargement immédiat, puis au démarrage :

```bash
sudo modprobe kvm_amd
echo kvm_amd | sudo tee /etc/modules-load.d/kvm.conf
```

Si `modprobe` échoue, vérifiez que SVM (AMD-V) est activé dans le firmware (`grep -c svm /proc/cpuinfo` doit être non nul).

## 3. `/dev/kvm` présent mais refusé : groupe `kvm`

```bash
sudo usermod -aG kvm $USER
```

Fermez puis rouvrez la session (ou `newgrp kvm`) pour que le groupe soit pris en compte. Sans cela, `make run` et `make boot-test` se replient sur TCG et l'indiquent.

## 4. Ne charger la virtualisation que quand une VM tourne : `enable_virt_at_load`

Depuis le noyau 6.12, KVM active la virtualisation matérielle dès le chargement du module (paramètre `enable_virt_at_load`, ajouté par Sean Christopherson, voir le [correctif](https://lkml.iu.edu/hypermail/linux/kernel/2408.1/08185.html)). Conséquence : un autre hyperviseur qui veut aussi le processeur peut échouer tant que `kvm_amd` est chargé ; c'est le cas rapporté dans le [bug noyau 219602](https://bugzilla.kernel.org/show_bug.cgi?id=219602). **Typiquement : VirtualBox ne démarre plus ses VM tant que `kvm_amd` est chargé.** Inversement, charger `kvm_amd` pendant que des VM VirtualBox tournent peut entrer en conflit.

Vérifiez d'abord que le paramètre existe sur *votre* noyau hôte :

```bash
modinfo kvm | grep enable_virt_at_load
```

- Une ligne `parm: enable_virt_at_load:...` s'affiche : le paramètre existe, poursuivez.
- Rien ne s'affiche : votre noyau est plus ancien (ou KVM est compilé sans ce paramètre). Le réglage ci-dessous est inutile et `options kvm enable_virt_at_load=0` serait ignoré ; KVM ne prend alors le processeur qu'au lancement de la première VM.

Pour désactiver l'activation au chargement :

```bash
echo 'options kvm enable_virt_at_load=0' | sudo tee /etc/modprobe.d/kvm.conf
```

Redémarrez (ou rechargez `kvm_amd` puis `kvm`, hors de toute VM). Vérification : `cat /sys/module/kvm/parameters/enable_virt_at_load` doit afficher `N`.

!!! note "Source à confirmer sur l'hôte"
    Le paramètre est décrit dans le correctif et le rapport de bug cités plus haut ; la commande `modinfo` ci-dessus reste la seule vérification qui fait foi pour votre noyau.
