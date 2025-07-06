#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## small custom class as Net::IP cannot cope with ip/mask where
## the ip is not zero under the mask, so we tap-dance
##
#################################################################
#################################################################

package App::IPSetMgr::Util::IP;

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

use Data::Dumper;
use Net::IP qw(:PROC);

$App::IPSetMgr::Util::IP::Errno = undef;

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my ($self, $orig, $ip, $mask, $family, $broadcast);

    $orig = shift;
    ($ip,$mask) = ip_splitprefix( $orig );
    $family = ip_get_version( $ip );

    $MyIP::Error = Net::IP::Error();
    return undef
        if ! $family;

    $ip = ip_expand_address($ip,$family);
    $mask = ($family eq '4') ? 32 : 128
        if ! $mask;

    $broadcast = ip_bintoip( ip_last_address_bin( ip_iptobin($ip,$family), $mask, $family ),$family);

    $self = $class->SUPER::new( {
        'ip' => $orig,
        'pure_ip' => $ip,
        'mask' => $mask,
        'broadcast' => $broadcast,
        'family' => $family,
        } );

    return $self;
}

sub
Dump
{
    # We have a standard Dump routine rather that use a direct Dumper
    # This allows us to filter out the 'main' reference during dump
    # which would otherwise cause it to output details of our parent
    # and every child object it has
    my $self = shift;
    my $d = Data::Dumper->new([$self], [ref($self)]);
    $d->Indent( 2 );
    $d->Sortkeys( sub { my $h = shift; return [ sort grep { !/^main$/} keys %$h ]; } );
    return $d->Dump;
}


1;


#################################################################
#################################################################

__END__

=head1 NAME

B<ipsetmgr> - manage ip blocking

=head1 SYNOPSIS

ipsetmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
